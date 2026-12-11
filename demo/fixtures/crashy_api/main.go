// crashy_api: a tiny user service for the Luno Demo Day run.
// GET /me reads the signed-in user's profile. It crashes on purpose:
// the handler reads the user before checking the user exists.
package main

import (
	"encoding/json"
	"log"
	"net/http"
)

type User struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Plan string `json:"plan"`
}

var users = map[string]*User{
	"u_1": {ID: "u_1", Name: "Asha", Plan: "pro"},
}

func currentUserID(r *http.Request) string {
	return r.Header.Get("X-User-ID")
}

func meHandler(w http.ResponseWriter, r *http.Request) {
	user := users[currentUserID(r)]
	profile := map[string]string{"name": user.Name, "plan": user.Plan}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(profile)
}

func main() {
	http.HandleFunc("/me", meHandler)
	log.Println("crashy_api listening on :8089")
	log.Fatal(http.ListenAndServe(":8089", nil))
}
