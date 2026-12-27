package syncserver

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"sync"
	"time"

	_ "modernc.org/sqlite"
)

type Device struct {
	TokenSHA256 string `json:"tokenSHA256"`
	// Only explicitly authorized historic LAN actors may be imported during migration.
	ImportActors []string `json:"importActors,omitempty"`
}
type Config struct {
	RealmID string            `json:"realmID"`
	Devices map[string]Device `json:"devices"`
}
type Exchange struct {
	Version      int              `json:"version"`
	ServerID     string           `json:"serverID"`
	DeviceID     string           `json:"deviceID"`
	Operations   []Operation      `json:"operations"`
	Acknowledged []string         `json:"acknowledged"`
	Revision     map[string]int64 `json:"revision"`
	Confirmed    []string         `json:"confirmed"`
}
type Response struct {
	Version      int               `json:"version"`
	DeviceID     string            `json:"deviceID"`
	Actor        string            `json:"actor"`
	Operations   []json.RawMessage `json:"operations"`
	Acknowledged []string          `json:"acknowledged"`
	Remaining    bool              `json:"remaining"`
}
type Server struct {
	db       *sql.DB
	config   Config
	mu       sync.Mutex
	requests map[string]window
}
type window struct {
	start time.Time
	count int
}

var errConflict = errors.New("conflicting operation")
var errUnauthorized = errors.New("unauthorized operation")

func Open(path string, config Config) (*Server, error) {
	if !uuidPattern.MatchString(config.RealmID) || len(config.Devices) == 0 || len(config.Devices) > 64 {
		return nil, errInvalid
	}
	seen := map[string]bool{}
	imports := map[string]bool{}
	for actor, d := range config.Devices {
		hash, err := hex.DecodeString(d.TokenSHA256)
		if !uuidPattern.MatchString(actor) || actor == config.RealmID || err != nil || len(hash) != 32 || seen[strings.ToLower(d.TokenSHA256)] || len(d.ImportActors) > 64 {
			return nil, errInvalid
		}
		seen[strings.ToLower(d.TokenSHA256)] = true
		for _, a := range d.ImportActors {
			if !uuidPattern.MatchString(a) || a == config.RealmID || a == actor || imports[a] {
				return nil, errInvalid
			}
			imports[a] = true
			if _, active := config.Devices[a]; active {
				return nil, errInvalid
			}
		}
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`
		PRAGMA foreign_keys=ON;
		PRAGMA journal_mode=WAL;
		PRAGMA synchronous=FULL;
		PRAGMA busy_timeout=5000;
		CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
		CREATE TABLE IF NOT EXISTS operation (
			position INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, actor TEXT NOT NULL,
			sequence INTEGER NOT NULL, payload BLOB NOT NULL, UNIQUE(actor,sequence));
		CREATE TABLE IF NOT EXISTS revision (actor TEXT PRIMARY KEY, sequence INTEGER NOT NULL);
		CREATE TABLE IF NOT EXISTS source_owner (source_id TEXT PRIMARY KEY, song_id TEXT NOT NULL);
		CREATE INDEX IF NOT EXISTS source_owner_song ON source_owner(song_id);
		CREATE TABLE IF NOT EXISTS ack (device TEXT NOT NULL, operation_id TEXT NOT NULL REFERENCES operation(id), PRIMARY KEY(device,operation_id));
	`)
	if err == nil {
		_, err = db.Exec("INSERT OR IGNORE INTO metadata VALUES('realm',?)", config.RealmID)
	}
	if err == nil {
		var realm string
		err = db.QueryRow("SELECT value FROM metadata WHERE key='realm'").Scan(&realm)
		if err == nil && realm != config.RealmID {
			err = errConflict
		}
	}
	if err != nil {
		db.Close()
		return nil, err
	}
	return &Server{db: db, config: config, requests: map[string]window{}}, nil
}
func (s *Server) Close() error { return s.db.Close() }

func (s *Server) authenticate(actor, header string) (Device, bool) {
	d, ok := s.config.Devices[actor]
	token := strings.TrimPrefix(header, "Bearer ")
	if !ok || token == header || !tokenPattern.MatchString(token) {
		return Device{}, false
	}
	expected, _ := hex.DecodeString(d.TokenSHA256)
	actual := sha256.Sum256([]byte(token))
	return d, subtle.ConstantTimeCompare(expected, actual[:]) == 1
}
func (s *Server) allow(actor string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	w := s.requests[actor]
	if now.Sub(w.start) >= time.Minute {
		w = window{start: now}
	}
	w.count++
	s.requests[actor] = w
	return w.count <= 180
}
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	fail := func(code int) { w.WriteHeader(code); _, _ = w.Write([]byte(`{"error":"request_rejected"}`)) }
	// TLS must terminate here; reverse proxy support requires a separate trusted-boundary design.
	if r.TLS == nil || r.Method != http.MethodPost || r.URL.Path != "/v1/cloud/sync" || r.URL.RawQuery != "" {
		fail(http.StatusBadRequest)
		return
	}
	actor := r.Header.Get("X-BBPlayer-Device")
	d, ok := s.authenticate(actor, r.Header.Get("Authorization"))
	if !ok {
		fail(http.StatusUnauthorized)
		return
	}
	if !s.allow(actor) {
		fail(http.StatusTooManyRequests)
		return
	}
	body := http.MaxBytesReader(w, r.Body, maxBody)
	defer body.Close()
	decoder := json.NewDecoder(body)
	decoder.DisallowUnknownFields()
	var req Exchange
	if err := decoder.Decode(&req); err != nil || decoder.Decode(new(any)) != io.EOF || req.Version != 1 || req.ServerID != s.config.RealmID ||
		req.DeviceID != actor || req.Operations == nil || req.Acknowledged == nil || req.Revision == nil || req.Confirmed == nil || len(req.Operations) > pageCount || len(req.Acknowledged) > pageCount || len(req.Revision) > 64 || len(req.Confirmed) > 64 {
		fail(http.StatusBadRequest)
		return
	}
	res, err := s.exchange(r.Context(), d, req)
	if err != nil {
		switch {
		case errors.Is(err, errUnauthorized):
			fail(http.StatusUnauthorized)
		case errors.Is(err, errConflict):
			fail(http.StatusConflict)
		case errors.Is(err, errInvalid):
			fail(http.StatusBadRequest)
		default:
			fail(http.StatusServiceUnavailable)
		}
		return
	}
	encoder := json.NewEncoder(w)
	encoder.SetEscapeHTML(false)
	_ = encoder.Encode(res)
}
func (s *Server) exchange(ctx context.Context, d Device, req Exchange) (Response, error) {
	res := Response{Version: 1, DeviceID: s.config.RealmID, Actor: s.config.RealmID, Operations: []json.RawMessage{}, Acknowledged: []string{}}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return res, err
	}
	defer tx.Rollback()
	if err = checkBaseline(ctx, tx, req); err != nil {
		return res, err
	}
	authorized := map[string]bool{req.DeviceID: true}
	for _, a := range d.ImportActors {
		authorized[a] = true
	}
	uploaded := map[string]bool{}
	for _, op := range req.Operations {
		if uploaded[op.ID] {
			return res, errInvalid
		}
		uploaded[op.ID] = true
		if !validOperation(op) || op.Sequence > req.Revision[op.Actor] {
			return res, errInvalid
		}
		for actor, sequence := range op.Context {
			if req.Revision[actor] < sequence {
				return res, errInvalid
			}
		}
		var buffer bytes.Buffer
		encoder := json.NewEncoder(&buffer)
		encoder.SetEscapeHTML(false)
		if err = encoder.Encode(op); err != nil {
			return res, errInvalid
		}
		payload := bytes.TrimSuffix(buffer.Bytes(), []byte("\n"))
		if len(payload) > maxOperation {
			return res, errInvalid
		}
		var id string
		var old []byte
		err = tx.QueryRowContext(ctx, "SELECT id,payload FROM operation WHERE id=? OR (actor=? AND sequence=?)", op.ID, op.Actor, op.Sequence).Scan(&id, &old)
		if err == nil {
			if id != op.ID || !bytes.Equal(old, payload) {
				return res, errConflict
			}
		} else if !errors.Is(err, sql.ErrNoRows) {
			return res, err
		} else {
			if !authorized[op.Actor] {
				return res, errUnauthorized
			}
			for actor, sequence := range op.Context {
				var revision int64
				err = tx.QueryRowContext(ctx, "SELECT sequence FROM revision WHERE actor=?", actor).Scan(&revision)
				if err != nil && !errors.Is(err, sql.ErrNoRows) {
					return res, err
				}
				if revision < sequence {
					return res, errConflict
				}
			}
			var revision int64
			err = tx.QueryRowContext(ctx, "SELECT sequence FROM revision WHERE actor=?", op.Actor).Scan(&revision)
			if err != nil && !errors.Is(err, sql.ErrNoRows) {
				return res, err
			}
			if revision+1 != op.Sequence {
				return res, errConflict
			}
			if revision == 0 {
				var actors int
				if err = tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM revision").Scan(&actors); err != nil {
					return res, err
				}
				if actors >= 64 {
					return res, errConflict
				}
			}
			if err = checkReferences(ctx, tx, op); err != nil {
				return res, err
			}
			if _, err = tx.ExecContext(ctx, "INSERT INTO operation(id,actor,sequence,payload) VALUES(?,?,?,?)", op.ID, op.Actor, op.Sequence, payload); err != nil {
				return res, err
			}
			if _, err = tx.ExecContext(ctx, "INSERT INTO revision VALUES(?,?) ON CONFLICT(actor) DO UPDATE SET sequence=excluded.sequence", op.Actor, op.Sequence); err != nil {
				return res, err
			}
		}
		res.Acknowledged = append(res.Acknowledged, op.ID)
		if _, err = tx.ExecContext(ctx, "INSERT OR IGNORE INTO ack VALUES(?,?)", req.DeviceID, op.ID); err != nil {
			return res, err
		}
	}
	for _, id := range req.Acknowledged {
		if !uuidPattern.MatchString(id) {
			return res, errInvalid
		}
		var actor string
		var sequence int64
		if err = tx.QueryRowContext(ctx, "SELECT actor,sequence FROM operation WHERE id=?", id).Scan(&actor, &sequence); errors.Is(err, sql.ErrNoRows) {
			return res, errInvalid
		} else if err != nil {
			return res, err
		}
		if req.Revision[actor] < sequence {
			return res, errConflict
		}
		if _, err = tx.ExecContext(ctx, "INSERT OR IGNORE INTO ack VALUES(?,?)", req.DeviceID, id); err != nil {
			return res, err
		}
	}
	rows, err := tx.QueryContext(ctx, "SELECT payload FROM operation o WHERE NOT EXISTS (SELECT 1 FROM ack a WHERE a.device=? AND a.operation_id=o.id) ORDER BY position LIMIT ?", req.DeviceID, pageCount+1)
	if err != nil {
		return res, err
	}
	size := 0
	for rows.Next() {
		var payload []byte
		if err = rows.Scan(&payload); err != nil {
			rows.Close()
			return res, err
		}
		if len(res.Operations) >= pageCount || len(res.Operations) > 0 && size+len(payload) > pageBytes {
			res.Remaining = true
			break
		}
		res.Operations = append(res.Operations, json.RawMessage(payload))
		size += len(payload)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return res, err
	}
	if err = tx.Commit(); err != nil {
		return res, err
	}
	return res, nil
}

// Reject invalid cross-library source identities before they enter the shared log.
// This is a transport guard, not a replacement for each client's projection.
func checkReferences(ctx context.Context, tx *sql.Tx, op Operation) error {
	hasSong := func(song string) error {
		var n int
		if err := tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM source_owner WHERE song_id=?", song).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			return errConflict
		}
		return nil
	}
	if raw, ok := op.Value["source"]; ok {
		source := raw.(map[string]any)
		song := source["songID"].(string)
		id := source["track"].(map[string]any)["id"].(string)
		if strings.HasPrefix(op.Field, "archive:") {
			if err := hasSong(song); err != nil {
				return err
			}
		}
		if _, err := tx.ExecContext(ctx, "INSERT OR IGNORE INTO source_owner VALUES(?,?)", id, song); err != nil {
			return err
		}
		var owner string
		if err := tx.QueryRowContext(ctx, "SELECT song_id FROM source_owner WHERE source_id=?", id).Scan(&owner); err != nil {
			return err
		}
		if owner != song {
			return errConflict
		}
	}
	if op.Field == "liked" {
		return hasSong(op.Entity[5:])
	}
	if strings.HasPrefix(op.Field, "entry:") && op.Value["flag"] == true {
		return hasSong(op.Field[6:])
	}
	if op.Field == "order" {
		for _, member := range op.Value["order"].([]any) {
			if err := hasSong(member.(string)); err != nil {
				return err
			}
		}
	}
	if op.Field == "lyrics" {
		var n int
		if err := tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM source_owner WHERE source_id=?", strings.TrimPrefix(op.Entity, "source:")).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			return errConflict
		}
	}
	return nil
}

// Detect loss of either side's acknowledged history before accepting any new operations.
// The current vector may include unsent local or imported operations; only witnesses
// prove the server previously possessed an operation.
func checkBaseline(ctx context.Context, tx *sql.Tx, req Exchange) error {
	for actor, sequence := range req.Revision {
		if !uuidPattern.MatchString(actor) || sequence < 0 || sequence >= maxSequence || actor == req.ServerID {
			return errInvalid
		}
	}
	var own int64
	err := tx.QueryRowContext(ctx, "SELECT sequence FROM revision WHERE actor=?", req.DeviceID).Scan(&own)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	if own > req.Revision[req.DeviceID] {
		return errConflict
	}
	rows, err := tx.QueryContext(ctx, "SELECT o.actor,MAX(o.sequence) FROM ack a JOIN operation o ON o.id=a.operation_id WHERE a.device=? GROUP BY o.actor", req.DeviceID)
	if err != nil {
		return err
	}
	for rows.Next() {
		var actor string
		var sequence int64
		if err = rows.Scan(&actor, &sequence); err != nil {
			rows.Close()
			return err
		}
		if req.Revision[actor] < sequence {
			rows.Close()
			return errConflict
		}
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	seen := map[string]bool{}
	actors := map[string]bool{}
	for _, id := range req.Confirmed {
		if !uuidPattern.MatchString(id) || seen[id] {
			return errInvalid
		}
		seen[id] = true
		var actor string
		var sequence int64
		err = tx.QueryRowContext(ctx, "SELECT actor,sequence FROM operation WHERE id=?", id).Scan(&actor, &sequence)
		if errors.Is(err, sql.ErrNoRows) {
			return errConflict
		}
		if err != nil {
			return err
		}
		if actors[actor] || req.Revision[actor] < sequence {
			return errConflict
		}
		actors[actor] = true
	}
	return nil
}
