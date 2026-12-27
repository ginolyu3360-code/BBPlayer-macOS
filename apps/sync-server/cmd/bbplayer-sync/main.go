package main

import (
	"crypto/tls"
	"encoding/json"
	"flag"
	"log"
	"net/http"
	"os"
	"syscall"
	"time"

	syncserver "bbplayer/sync-server"
)

func main() {
	syscall.Umask(0077)
	configPath := flag.String("config", "", "Path to externally provisioned device hash configuration")
	database := flag.String("db", "", "Private SQLite database path")
	address := flag.String("listen", "127.0.0.1:8443", "Explicit HTTPS listen address")
	cert := flag.String("cert", "", "Existing HTTPS certificate file")
	key := flag.String("key", "", "Existing HTTPS private key file")
	flag.Parse()
	if *configPath == "" || *database == "" || *cert == "" || *key == "" {
		log.Fatal("config, db, cert and key are required; no credentials are generated")
	}
	info, err := os.Stat(*configPath)
	if err != nil || info.Mode().Perm()&0077 != 0 {
		log.Fatal("configuration must exist with private permissions")
	}
	file, err := os.Open(*configPath)
	if err != nil {
		log.Fatal("cannot open configuration")
	}
	var config syncserver.Config
	decoder := json.NewDecoder(file)
	decoder.DisallowUnknownFields()
	err = decoder.Decode(&config)
	file.Close()
	if err != nil {
		log.Fatal("invalid configuration")
	}
	server, err := syncserver.Open(*database, config)
	if err != nil {
		log.Fatal("cannot open synchronization database")
	}
	defer server.Close()
	httpServer := &http.Server{Addr: *address, Handler: server, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 60 * time.Second, WriteTimeout: 60 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192, TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12}}
	if err = httpServer.ListenAndServeTLS(*cert, *key); err != nil {
		log.Fatal("HTTPS listener stopped")
	}
}
