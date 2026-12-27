package syncserver

import (
	"bytes"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

// Test-only bridge to the real HTTP handler. No listener, certificate or
// provisioned credentials. The explicit DB path must belong to a test fixture.
func TestLocalCloudBridge(t *testing.T) {
	path := os.Getenv("BBPLAYER_TEST_BRIDGE_DB")
	if path == "" {
		t.Skip("requires an isolated cross-client fixture")
	}
	marker, err := os.ReadFile(filepath.Join(filepath.Dir(path), ".bbplayer-cloud-fixture"))
	if err != nil || string(marker) != "bbplayer-cloud-integration-v1" ||
		(filepath.Base(path) != "server.sqlite" && filepath.Base(path) != "server-old.sqlite") {
		t.Fatal("refusing a non-fixture database")
	}
	actor := os.Getenv("BBPLAYER_TEST_BRIDGE_ACTOR")
	if actor != actorA && actor != actorB {
		t.Fatal("unknown fixture actor")
	}
	body, err := io.ReadAll(io.LimitReader(os.Stdin, maxBody+1))
	if err != nil {
		t.Fatal(err)
	}
	s, err := Open(path, fixtureConfig())
	if err != nil {
		t.Fatal(err)
	}
	r := httptest.NewRequest(http.MethodPost, "https://example.invalid/v1/cloud/sync", bytes.NewReader(body))
	r.TLS = &tls.ConnectionState{Version: tls.VersionTLS13}
	r.Header.Set("Authorization", "Bearer "+fixtureToken(actor))
	r.Header.Set("X-BBPlayer-Device", actor)
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	out, err := json.Marshal(struct {
		Status int             `json:"status"`
		Body   json.RawMessage `json:"body"`
	}{w.Code, w.Body.Bytes()})
	if err != nil {
		t.Fatal(err)
	}
	fmt.Printf("BBPLAYER_RESPONSE=%s\n", out)
}
