package syncserver

import (
	"bytes"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const actorA = "00000000-0000-0000-0000-000000000001"
const actorB = "00000000-0000-0000-0000-000000000002"
const realm = "00000000-0000-0000-0000-000000000099"

func fixtureToken(actor string) string {
	if actor == actorA {
		return strings.Repeat("a", 43)
	}
	return strings.Repeat("b", 43)
}
func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}
func fixtureConfig() Config {
	return Config{RealmID: realm, Devices: map[string]Device{
		actorA: {TokenSHA256: tokenHash(fixtureToken(actorA))},
		actorB: {TokenSHA256: tokenHash(fixtureToken(actorB))},
	}}
}
func fixture(t *testing.T) []Operation {
	t.Helper()
	data, err := os.ReadFile("../macos/Tests/BBPlayerCoreTests/Fixtures/sync-v1.json")
	if err != nil {
		t.Fatal(err)
	}
	var seed struct {
		Operations []Operation `json:"operations"`
	}
	if err = json.Unmarshal(data, &seed); err != nil {
		t.Fatal(err)
	}
	return seed.Operations
}
func request(t *testing.T, s *Server, actor, header string, body Exchange, secure bool) (int, Response) {
	t.Helper()
	data, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	r := httptest.NewRequest(http.MethodPost, "https://example.invalid/v1/cloud/sync", bytes.NewReader(data))
	if secure {
		r.TLS = &tls.ConnectionState{Version: tls.VersionTLS13}
	} else {
		r.TLS = nil
	}
	r.Header.Set("Authorization", header)
	r.Header.Set("X-BBPlayer-Device", actor)
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	var out Response
	if w.Code == 200 {
		if err = json.Unmarshal(w.Body.Bytes(), &out); err != nil {
			t.Fatal(err)
		}
	}
	return w.Code, out
}
func send(t *testing.T, s *Server, actor string, ops []Operation, acks []string, revision map[string]int64) (int, Response) {
	t.Helper()
	if ops == nil {
		ops = []Operation{}
	}
	if acks == nil {
		acks = []string{}
	}
	return request(t, s, actor, "Bearer "+fixtureToken(actor), Exchange{Version: 1, ServerID: realm, DeviceID: actor, Operations: ops, Acknowledged: acks, Revision: revision, Confirmed: []string{}}, true)
}
func openFixture(t *testing.T) (*Server, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "library.sqlite")
	s, err := Open(path, fixtureConfig())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close() })
	return s, path
}
func TestTwoDevicesReplayAndRestart(t *testing.T) {
	s, path := openFixture(t)
	ops := fixture(t)
	code, out := send(t, s, actorA, ops, nil, map[string]int64{actorA: 4})
	if code != 200 || len(out.Acknowledged) != 4 || len(out.Operations) != 0 {
		t.Fatalf("upload: %d %+v", code, out)
	}
	code, out = send(t, s, actorA, ops, nil, map[string]int64{actorA: 4})
	if code != 200 || len(out.Acknowledged) != 4 {
		t.Fatal("idempotence failed")
	}
	code, out = send(t, s, actorB, nil, nil, map[string]int64{})
	if code != 200 || len(out.Operations) != 4 {
		t.Fatal("download failed")
	}
	code, out = send(t, s, actorB, nil, nil, map[string]int64{})
	if code != 200 || len(out.Operations) != 4 {
		t.Fatal("unacknowledged data lost")
	}
	ids := []string{}
	for _, op := range ops {
		ids = append(ids, op.ID)
	}
	code, out = send(t, s, actorB, nil, ids, map[string]int64{actorA: 4})
	if code != 200 || len(out.Operations) != 0 {
		t.Fatal("ack failed")
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	s, err := Open(path, fixtureConfig())
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	edit := Operation{Version: 1, ID: "00000000-0000-0000-0000-000000000105", Actor: actorB, Sequence: 1, Context: map[string]int64{actorA: 4}, Entity: ops[1].Entity, Field: "title", Value: map[string]any{"text": "New title"}}
	code, out = send(t, s, actorB, []Operation{edit}, nil, map[string]int64{actorA: 4, actorB: 1})
	if code != 200 || len(out.Acknowledged) != 1 {
		t.Fatal("second device edit failed")
	}
	code, out = send(t, s, actorA, nil, nil, map[string]int64{actorA: 4})
	if code != 200 || len(out.Operations) != 1 {
		t.Fatal("return edit failed")
	}
}
func TestRejectUnauthorizedWrongRealmAndMissingDependencies(t *testing.T) {
	s, _ := openFixture(t)
	ops := fixture(t)
	req := Exchange{Version: 1, ServerID: realm, DeviceID: actorA, Operations: ops, Acknowledged: []string{}, Revision: map[string]int64{actorA: 4}, Confirmed: []string{}}
	if c, _ := request(t, s, actorA, "Bearer "+fixtureToken(actorA), req, false); c != 400 {
		t.Fatal("accepted plaintext")
	}
	if c, _ := request(t, s, actorA, "Bearer "+fixtureToken(actorB), req, true); c != 401 {
		t.Fatal("accepted another device token")
	}
	req.ServerID = actorB
	if c, _ := request(t, s, actorA, "Bearer "+fixtureToken(actorA), req, true); c != 400 {
		t.Fatal("accepted wrong realm")
	}
	if c, _ := send(t, s, actorB, ops, nil, map[string]int64{actorA: 4}); c != 401 {
		t.Fatal("accepted impersonation")
	}
	if c, _ := send(t, s, actorA, ops[1:], nil, map[string]int64{actorA: 4}); c != 409 {
		t.Fatal("accepted missing dependency")
	}
	if c, out := send(t, s, actorB, nil, nil, map[string]int64{}); c != 200 || len(out.Operations) != 0 {
		t.Fatal("rejected transaction persisted")
	}
}
func TestCollisionAndLocalFileRejectionAtomic(t *testing.T) {
	s, _ := openFixture(t)
	ops := fixture(t)
	bad := ops[0]
	bad.Value["source"].(map[string]any)["track"].(map[string]any)["localFileURL"] = "file:///private/fixture"
	if c, _ := send(t, s, actorA, ops, nil, map[string]int64{actorA: 4}); c != 400 {
		t.Fatal("accepted local path")
	}
	ops = fixture(t)
	if c, _ := send(t, s, actorA, ops, nil, map[string]int64{actorA: 4}); c != 200 {
		t.Fatal("valid fixture rejected")
	}
	ops[1].Value = map[string]any{"text": "Changed payload"}
	if c, _ := send(t, s, actorA, ops, nil, map[string]int64{actorA: 4}); c != 409 {
		t.Fatal("operation collision not rejected")
	}
	other := fixture(t)[0]
	other.ID = "00000000-0000-0000-0000-000000000201"
	other.Actor = actorB
	other.Entity = "song:00000000-0000-0000-0000-000000000022"
	other.Value["source"].(map[string]any)["songID"] = other.Entity[5:]
	if c, _ := send(t, s, actorB, []Operation{other}, nil, map[string]int64{actorB: 1}); c != 409 {
		t.Fatal("source ownership conflict not rejected")
	}
}
func TestMigrationAndRealmBinding(t *testing.T) {
	path := filepath.Join(t.TempDir(), "library.sqlite")
	cfg := fixtureConfig()
	delete(cfg.Devices, actorA)
	d := cfg.Devices[actorB]
	d.ImportActors = []string{actorA}
	cfg.Devices[actorB] = d
	s, err := Open(path, cfg)
	if err != nil {
		t.Fatal(err)
	}
	if c, _ := send(t, s, actorB, fixture(t), nil, map[string]int64{actorA: 4}); c != 200 {
		t.Fatal("explicit migration failed")
	}
	s.Close()
	cfg = fixtureConfig()
	s, err = Open(path, cfg)
	if err != nil {
		t.Fatal(err)
	}
	s.Close()
	cfg.RealmID = "00000000-0000-0000-0000-000000000098"
	if s, err = Open(path, cfg); err == nil {
		s.Close()
		t.Fatal("accepted different realm for existing DB")
	}
}

func TestBoundedPagingAndRevocation(t *testing.T) {
	s, path := openFixture(t)
	var ops []Operation
	for i := 1; i <= 70; i++ {
		context := map[string]int64{}
		if i > 1 {
			context[actorA] = int64(i - 1)
		}
		ops = append(ops, Operation{Version: 1, ID: fmt.Sprintf("00000000-0000-0000-0000-%012d", 1000+i), Actor: actorA, Sequence: int64(i), Context: context, Entity: "playlist:test", Field: "title", Value: map[string]any{"text": strings.Repeat("x", 4096)}})
	}
	if code, _ := send(t, s, actorA, ops, nil, map[string]int64{actorA: 70}); code != 200 {
		t.Fatalf("large seed rejected: %d", code)
	}
	received := 0
	var pending []string
	for i := 0; i < 10; i++ {
		code, out := send(t, s, actorB, nil, pending, map[string]int64{actorA: int64(received)})
		if code != 200 {
			t.Fatal("page request failed")
		}
		size := 0
		pending = nil
		for _, payload := range out.Operations {
			size += len(payload)
			var operation Operation
			if err := json.Unmarshal(payload, &operation); err != nil {
				t.Fatal(err)
			}
			received++
			if operation.Sequence != int64(received) {
				t.Fatal("out-of-order page")
			}
			pending = append(pending, operation.ID)
		}
		if size > pageBytes || len(out.Operations) > pageCount {
			t.Fatal("page bound exceeded")
		}
		if len(out.Operations) == 0 && !out.Remaining {
			break
		}
	}
	if received != len(ops) {
		t.Fatalf("received %d operations", received)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	cfg := fixtureConfig()
	delete(cfg.Devices, actorB)
	s, err := Open(path, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if code, _ := send(t, s, actorB, nil, nil, map[string]int64{}); code != 401 {
		t.Fatal("revoked device retained access")
	}
}

func TestRollbackAndInvalidAckRejected(t *testing.T) {
	s, _ := openFixture(t)
	ops := fixture(t)
	known := map[string]int64{actorA: 4}
	if c, _ := send(t, s, actorA, ops, nil, known); c != 200 {
		t.Fatal(c)
	}
	if c, _ := send(t, s, actorB, nil, []string{ops[3].ID}, map[string]int64{actorA: 3}); c != 409 {
		t.Fatal("accepted premature acknowledgement", c)
	}
	if c, out := send(t, s, actorB, nil, nil, map[string]int64{}); c != 200 || len(out.Operations) != 4 {
		t.Fatal("failed ACK altered delivery", c)
	}
	if c, _ := send(t, s, actorB, nil, []string{ops[3].ID}, known); c != 200 {
		t.Fatal(c)
	}
	if c, _ := send(t, s, actorB, nil, nil, map[string]int64{actorA: 3}); c != 409 {
		t.Fatal("accepted rolled-back peer", c)
	}
	if c, _ := send(t, s, actorA, nil, nil, map[string]int64{actorA: 3}); c != 409 {
		t.Fatal("accepted rolled-back local actor", c)
	}
	empty, _ := openFixture(t)
	req := Exchange{Version: 1, ServerID: realm, DeviceID: actorA, Operations: []Operation{}, Acknowledged: []string{}, Revision: known, Confirmed: []string{ops[3].ID}}
	if c, _ := request(t, empty, actorA, "Bearer "+fixtureToken(actorA), req, true); c != 409 {
		t.Fatal("accepted rolled-back server", c)
	}
	if c, _ := request(t, s, actorA, "Bearer "+fixtureToken(actorA), req, true); c != 200 {
		t.Fatal("valid witness rejected", c)
	}
	req.Confirmed = append(req.Confirmed, ops[3].ID)
	if c, _ := request(t, s, actorA, "Bearer "+fixtureToken(actorA), req, true); c != 400 {
		t.Fatal("accepted duplicate witness", c)
	}
}

func TestDuplicateImportAndUploadAndPortableEncoding(t *testing.T) {
	cfg := fixtureConfig()
	historic := "00000000-0000-0000-0000-000000000003"
	for actor, d := range cfg.Devices {
		d.ImportActors = []string{historic}
		cfg.Devices[actor] = d
	}
	if s, err := Open(filepath.Join(t.TempDir(), "duplicate.sqlite"), cfg); err == nil {
		s.Close()
		t.Fatal("duplicate historical actor ownership accepted")
	}
	s, _ := openFixture(t)
	op := Operation{Version: 1, ID: "00000000-0000-0000-0000-000000000301", Actor: actorA, Sequence: 1, Context: map[string]int64{}, Entity: "playlist:test", Field: "title", Value: map[string]any{"text": "<fixture> & /"}}
	known := map[string]int64{actorA: 1}
	if c, _ := send(t, s, actorA, []Operation{op, op}, nil, known); c != 400 {
		t.Fatal("duplicate upload accepted", c)
	}
	if c, out := send(t, s, actorB, nil, nil, map[string]int64{}); c != 200 || len(out.Operations) != 0 {
		t.Fatal("duplicate upload partially committed", c)
	}
	if c, _ := send(t, s, actorA, []Operation{op}, nil, known); c != 200 {
		t.Fatal(c)
	}
	if c, out := send(t, s, actorB, nil, nil, map[string]int64{}); c != 200 || len(out.Operations) != 1 || !bytes.Contains(out.Operations[0], []byte("<fixture> & /")) {
		t.Fatal("portable text encoding changed", c)
	}
}

func TestSingleOperationLargerThanPageTarget(t *testing.T) {
	s, _ := openFixture(t)
	base := fixture(t)[0]
	large := Operation{Version: 1, ID: "00000000-0000-0000-0000-000000000401", Actor: actorA, Sequence: 2, Context: map[string]int64{actorA: 1}, Entity: "source:bilibili:fixture:video", Field: "lyrics", Value: map[string]any{"lyrics": map[string]any{"source": "manual", "offset": 0, "lines": []any{map[string]any{"start": 0, "end": 1, "text": strings.Repeat("x", 140*1024), "words": []any{}}}}}}
	trailing := Operation{Version: 1, ID: "00000000-0000-0000-0000-000000000402", Actor: actorA, Sequence: 3, Context: map[string]int64{actorA: 2}, Entity: base.Entity, Field: "liked", Value: map[string]any{"flag": true}}
	if c, _ := send(t, s, actorA, []Operation{base, large, trailing}, nil, map[string]int64{actorA: 3}); c != 200 {
		t.Fatal("upload rejected", c)
	}
	var ack []string
	for i, want := range []Operation{base, large, trailing} {
		code, out := send(t, s, actorB, nil, ack, map[string]int64{actorA: int64(i)})
		if code != 200 || len(out.Operations) != 1 || out.Remaining != (i < 2) {
			t.Fatalf("page %d: status %d, count %d, remaining %t", i, code, len(out.Operations), out.Remaining)
		}
		var got Operation
		if err := json.Unmarshal(out.Operations[0], &got); err != nil || got.ID != want.ID {
			t.Fatalf("page %d: wrong operation, %v", i, err)
		}
		if i == 1 && (len(out.Operations[0]) <= pageBytes || len(out.Operations[0]) > maxOperation) {
			t.Fatal("fixture not between page target and hard limit")
		}
		ack = []string{got.ID}
	}
	if c, out := send(t, s, actorB, nil, ack, map[string]int64{actorA: 3}); c != 200 || len(out.Operations) != 0 || out.Remaining {
		t.Fatal("large operation not durably acknowledged", c)
	}
	// The target is soft, but the per-operation cap is not. A failed
	// oversized upload must roll back a valid preceding operation as well.
	next := trailing
	next.ID = "00000000-0000-0000-0000-000000000403"
	next.Sequence = 4
	next.Context = map[string]int64{actorA: 3}
	oversized := large
	oversized.ID = "00000000-0000-0000-0000-000000000404"
	oversized.Sequence = 5
	oversized.Context = map[string]int64{actorA: 4}
	oversized.Value = map[string]any{"lyrics": map[string]any{"source": "manual", "offset": 0, "lines": []any{map[string]any{"start": 0, "end": 1, "text": strings.Repeat("x", maxOperation), "words": []any{}}}}}
	if c, _ := send(t, s, actorA, []Operation{next, oversized}, nil, map[string]int64{actorA: 5}); c != 400 {
		t.Fatal("over-limit operation was accepted", c)
	}
	if c, out := send(t, s, actorB, nil, nil, map[string]int64{actorA: 3}); c != 200 || len(out.Operations) != 0 || out.Remaining {
		t.Fatal("failed oversized operation left partial upload", c)
	}

}
