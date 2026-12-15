package cli

import (
	"context"
	"fmt"
	"strings"

	"github.com/spf13/cobra"

	"neotunnel/internal/instance"
	"neotunnel/internal/xui"
)

func xuiCmd() *cobra.Command {
	cmd := &cobra.Command{Use: "xui", Short: "Install and manage the Xray panel beside SOPR TUN"}
	cmd.AddCommand(&cobra.Command{
		Use:   "status",
		Short: "Show local Xray panel status",
		Run: func(*cobra.Command, []string) {
			printXUIStatus(xui.LocalStatus())
		},
	})
	cmd.AddCommand(&cobra.Command{
		Use:   "install",
		Short: "Build and install the pinned v2.8.1 panel",
		RunE: func(*cobra.Command, []string) error {
			if err := requireRoot(); err != nil {
				return err
			}
			fmt.Println(dim("Building the panel from its pinned source. This can take several minutes."))
			res, err := xui.Install(context.Background())
			if err != nil {
				return err
			}
			printXUIStatus(res.Status)
			if res.Credentials != nil {
				printXUICredentials(*res.Credentials)
			} else {
				fmt.Println(dim("Existing Xray panel settings and credentials were preserved."))
			}
			return nil
		},
	})
	for _, action := range []string{"start", "stop", "restart"} {
		action := action
		cmd.AddCommand(&cobra.Command{
			Use:   action,
			Short: action + " the Xray panel service",
			RunE: func(*cobra.Command, []string) error {
				if err := requireRoot(); err != nil {
					return err
				}
				if err := xui.Control(action); err != nil {
					return err
				}
				word := map[string]string{"start": "started", "stop": "stopped", "restart": "restarted"}[action]
				success("Xray panel %s", word)
				return nil
			},
		})
	}
	cmd.AddCommand(&cobra.Command{
		Use:   "credentials",
		Short: "Reset the Xray panel login and show it once",
		RunE: func(*cobra.Command, []string) error {
			if err := requireRoot(); err != nil {
				return err
			}
			c, err := xui.ResetCredentials()
			if err != nil {
				return err
			}
			printXUICredentials(c)
			return nil
		},
	})
	var purge bool
	uninstall := &cobra.Command{
		Use:   "uninstall",
		Short: "Remove the Xray panel; preserve its database by default",
		RunE: func(*cobra.Command, []string) error {
			if err := requireRoot(); err != nil {
				return err
			}
			if err := xui.Uninstall(purge); err != nil {
				return err
			}
			if purge {
				success("Xray panel and its data removed")
			} else {
				success("Xray panel removed; its database remains at /etc/x-ui")
			}
			return nil
		},
	}
	uninstall.Flags().BoolVar(&purge, "purge", false, "also permanently delete the panel database")
	cmd.AddCommand(uninstall)
	return cmd
}

func printXUIStatus(s xui.Status) {
	title("Xray panel")
	if !s.Installed {
		fmt.Println("  status  not installed")
		fmt.Printf("  install sudo %s xui install\n", instance.Current().Command)
		return
	}
	state := "stopped"
	if s.Running {
		state = "running"
	}
	fmt.Printf("  status   %s\n", state)
	fmt.Printf("  version  %s\n", s.Version)
	if s.Port > 0 {
		fmt.Printf("  port     %d\n", s.Port)
		fmt.Printf("  path     %s\n", s.BasePath)
	}
	if s.Port > 0 && s.BasePath != "" {
		proto := "http"
		if s.Secure {
			proto = "https"
		}
		fmt.Printf("  URL      %s://<server-ip>:%d%s\n", proto, s.Port, s.BasePath)
	}
	fmt.Println()
}

func printXUICredentials(c xui.Credentials) {
	title("Xray panel login")
	fmt.Printf("  address   %s\n", strings.Replace(c.URL, "127.0.0.1", "<server-ip>", 1))
	fmt.Printf("  username  %s\n", c.Username)
	fmt.Printf("  password  %s\n", c.Password)
	fmt.Printf("  Save these credentials now. Reset them with: sudo %s xui credentials\n", instance.Current().Command)
	fmt.Println()
}

