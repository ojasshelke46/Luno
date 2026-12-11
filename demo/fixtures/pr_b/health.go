package main

import (
	"encoding/json"
	"net/http"
	"time"
)

var startedAt = time.Now()

// healthHandler reports that the service is up and for how long.
func healthHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{
		"status":         "ok",
		"uptime_seconds": int(time.Since(startedAt).Seconds()),
	})
}
