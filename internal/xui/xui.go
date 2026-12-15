// Package xui installs and manages the separate Xray panel used alongside
// SOPR TUN. The upstream panel remains a separate executable and service.
package xui

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"neotunnel/internal/instance"
)

var opMu sync.Mutex

const (
	Version    = "v2.8.1"
	Bin        = "/usr/local/x-ui/x-ui"
	InstallDir = "/usr/local/x-ui"
	Service    = "x-ui"
	DBPath     = "/etc/x-ui/x-ui.db"
)

// Status describes the local panel without revealing its login credentials.
type Status struct {
	Installed bool   `json:"installed"`
	Running   bool   `json:"running"`
	Version   string `json:"version,omitempty"`
	Port      int    `json:"port,omitempty"`
	BasePath  string `json:"base_path,omitempty"`
	Secure    bool   `json:"secure,omitempty"`
}

// Credentials are returned only after installation or an explicit reset.
type Credentials struct {
	URL      string `json:"url"`
	Username string `json:"username"`
	Password string `json:"password"`
}

// InstallResult distinguishes a fresh install (credentials are available)
// from a rebuild/upgrade that preserved the existing database.
type InstallResult struct {
	Status      Status       `json:"status"`
	Credentials *Credentials `json:"credentials,omitempty"`
	Preserved   bool         `json:"preserved"`
}

// LocalStatus reads the service and settings from this server.
func LocalStatus() Status {
	var s Status
	if st, err := os.Stat(Bin); err != nil || st.IsDir() {
		return s
	}
	s.Installed = true
	s.Running = commandOK("systemctl", "is-active", "--quiet", Service)
	if out, err := exec.Command(Bin, "-v").CombinedOutput(); err == nil {
		s.Version = strings.TrimSpace(string(out))
	}
	if out, err := exec.Command(Bin, "setting", "-show", "true").CombinedOutput(); err == nil {
		settings := string(out)
		s.Secure = strings.Contains(settings, "Panel is secure with SSL")
		for _, line := range strings.Split(settings, "\n") {
			key, val, ok := strings.Cut(strings.TrimSpace(line), ":")
			if !ok {
				continue
			}
			val = strings.TrimSpace(val)
			switch key {
			case "port":
				s.Port, _ = strconv.Atoi(val)
			case "webBasePath":
				s.BasePath = "/" + strings.Trim(val, "/") + "/"
			}
		}
	}
	return s
}

// Install verifies and installs the panel. Only the CLI streams progress.
// The structured result on stdout can include login details and stays private.
func Install(ctx context.Context, progress io.Writer) (InstallResult, error) {
	var result InstallResult
	opMu.Lock()
	defer opMu.Unlock()
	if os.Geteuid() != 0 {
		return result, errors.New("run as root to install the Xray panel")
	}
	ctx, cancel := context.WithTimeout(ctx, 30*time.Minute)
	defer cancel()
	var stdout, stderr bytes.Buffer
	cmd := exec.CommandContext(ctx, "bash", "-c", installScript)
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	cmd.Env = append(os.Environ(), "SOPR_XUI_VERSION="+Version,
		"SOPR_XUI_LOW_MEMORY="+strconv.FormatBool(instance.LowMemory()),
		"SOPR_XUI_PROGRESS="+strconv.FormatBool(progress != nil))
	if progress != nil {
		cmd.Stderr = progress
	}
	if err := cmd.Run(); err != nil {
		if ctx.Err() != nil {
			return result, fmt.Errorf("Xray panel installation stopped: %w", ctx.Err())
		}
		detail := strings.TrimSpace(stderr.String())
		if progress == nil && detail != "" {
			return result, fmt.Errorf("Xray panel installation failed: %s", tail(detail, 1600))
		}
		return result, fmt.Errorf("Xray panel installation failed: %w", err)
	}
	for _, line := range strings.Split(stdout.String(), "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "SOPR_XUI_RESULT=") {
			continue
		}
		var payload struct {
			Fresh    bool   `json:"fresh"`
			Username string `json:"username"`
			Password string `json:"password"`
			Port     int    `json:"port"`
			Path     string `json:"path"`
		}
		if err := json.Unmarshal([]byte(strings.TrimPrefix(line, "SOPR_XUI_RESULT=")), &payload); err != nil {
			return result, fmt.Errorf("Xray panel installed but its result could not be read: %w", err)
		}
		result.Preserved = !payload.Fresh
		result.Status = LocalStatus()
		if payload.Fresh {
			secure := "http"
			if result.Status.Secure {
				secure = "https"
			}
			result.Credentials = &Credentials{
				URL:      fmt.Sprintf("%s://127.0.0.1:%d%s", secure, payload.Port, payload.Path),
				Username: payload.Username,
				Password: payload.Password,
			}
		}
		return result, nil
	}
	return result, errors.New("Xray panel installed but the installer did not return its status")
}

// Control starts, stops or restarts the service. action is an allow-listed
// systemd verb to keep callers from passing arbitrary commands.
func Control(action string) error {
	opMu.Lock()
	defer opMu.Unlock()
	if os.Geteuid() != 0 {
		return errors.New("run as root to manage the Xray panel")
	}
	switch action {
	case "start", "stop", "restart":
	default:
		return fmt.Errorf("unsupported Xray panel action %q", action)
	}
	if !LocalStatus().Installed {
		return errors.New("the Xray panel is not installed")
	}
	if out, err := exec.Command("systemctl", action, Service).CombinedOutput(); err != nil {
		return fmt.Errorf("systemctl %s %s: %s", action, Service, strings.TrimSpace(string(out)))
	}
	return nil
}

// ResetCredentials changes both login values and returns them once. Existing
// panel inbounds and settings are left intact.
func ResetCredentials() (Credentials, error) {
	var c Credentials
	opMu.Lock()
	defer opMu.Unlock()
	if os.Geteuid() != 0 {
		return c, errors.New("run as root to reset Xray panel credentials")
	}
	s := LocalStatus()
	if !s.Installed {
		return c, errors.New("the Xray panel is not installed")
	}
	if s.Port == 0 || s.BasePath == "//" || s.BasePath == "/" {
		return c, errors.New("could not read the panel port and private path")
	}
	user, err := randomToken(12)
	if err != nil {
		return c, err
	}
	pass, err := randomToken(24)
	if err != nil {
		return c, err
	}
	out, err := exec.Command(Bin, "setting", "-username", user, "-password", pass).CombinedOutput()
	if err != nil {
		return c, fmt.Errorf("reset Xray panel credentials: %s", strings.TrimSpace(string(out)))
	}
	proto := "http"
	if s.Secure {
		proto = "https"
	}
	c = Credentials{URL: fmt.Sprintf("%s://127.0.0.1:%d%s", proto, s.Port, s.BasePath), Username: user, Password: pass}
	return c, nil
}

// Uninstall removes the panel service and program, retaining /etc/x-ui by
// default. purge must be explicitly selected to delete its database.
func Uninstall(purge bool) error {
	opMu.Lock()
	defer opMu.Unlock()
	if os.Geteuid() != 0 {
		return errors.New("run as root to remove the Xray panel")
	}
	_ = exec.Command("systemctl", "disable", "--now", Service).Run()
	for _, p := range []string{filepath.Join("/etc/systemd/system", Service+".service"), "/usr/bin/x-ui", InstallDir} {
		if err := os.RemoveAll(p); err != nil {
			return fmt.Errorf("remove %s: %w", p, err)
		}
	}
	if purge {
		if err := os.RemoveAll(filepath.Dir(DBPath)); err != nil {
			return fmt.Errorf("remove Xray panel data: %w", err)
		}
	}
	_ = exec.Command("systemctl", "daemon-reload").Run()
	return nil
}

func randomToken(n int) (string, error) {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

func commandOK(name string, args ...string) bool { return exec.Command(name, args...).Run() == nil }

func tail(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[len(s)-n:]
}
