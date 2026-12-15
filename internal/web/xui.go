package web

import (
	"context"
	"net/http"
	"time"

	"neotunnel/internal/xui"
)

// xuiRoutes manages the optional Xray panel installed alongside SOPR TUN.
// The panel stays on its own port and base path; only its status and service
// lifecycle are exposed here.
func (s *Server) xuiRoutes(m *http.ServeMux) {
	m.HandleFunc("GET /api/xui", s.authed(func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, xui.LocalStatus())
	}))
	m.HandleFunc("POST /api/xui/install", s.authed(func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Minute)
		defer cancel()
		res, err := xui.Install(ctx, nil)
		reply(w, res, err)
	}))
	m.HandleFunc("POST /api/xui/action", s.authed(func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Action string }
		if readJSON(r, &req) != nil {
			fail(w, http.StatusBadRequest, "درخواست نامعتبر")
			return
		}
		if err := xui.Control(req.Action); err != nil {
			fail(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, xui.LocalStatus())
	}))
	m.HandleFunc("POST /api/xui/credentials", s.authed(func(w http.ResponseWriter, r *http.Request) {
		c, err := xui.ResetCredentials()
		reply(w, c, err)
	}))
	m.HandleFunc("POST /api/xui/uninstall", s.authed(func(w http.ResponseWriter, r *http.Request) {
		if err := xui.Uninstall(false); err != nil {
			fail(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, xui.LocalStatus())
	}))
}
