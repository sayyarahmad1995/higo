// Disposable integration fixture, not application code.
package main

import (
 "log"
 "net"
 "net/http"
 "os"
)

func main() {
 version, err := os.ReadFile("/fixture/version")
 if err != nil { log.Fatal(err) }
 h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
  switch r.URL.Path {
  case "/healthz", "/readyz":
   w.WriteHeader(http.StatusNoContent)
  case "/api/health":
   w.WriteHeader(http.StatusOK)
  case "/api/auth/me", "/internal/v1/geography/countries":
   w.WriteHeader(http.StatusUnauthorized)
  case "/api/v1/version", "/api/version":
   _, _ = w.Write(version)
  default:
   w.WriteHeader(http.StatusNotFound)
  }
 })
 if os.Getenv("HIGO_ADMIN_ADDR") != "" {
  log.Fatal(http.ListenAndServe("0.0.0.0:8090", h))
 }
 socket := os.Getenv("DEV_GATEWAY_SOCKET")
 if socket == "" { log.Fatal("missing fixture socket") }
 if err := os.Remove(socket); err != nil && !os.IsNotExist(err) { log.Fatal(err) }
 l, err := net.Listen("unix", socket)
 if err != nil { log.Fatal(err) }
 if err := os.Chmod(socket, 0666); err != nil { log.Fatal(err) }
 go func() { log.Fatal(http.Serve(l,h)) }()
 log.Fatal(http.ListenAndServe("127.0.0.1:8080", h))
}
