package syncserver

import (
	"encoding/json"
	"errors"
	"math"
	"net/url"
	"regexp"
	"strings"
)

const (
	maxOperation = 1 << 20
	maxBody      = 2 << 20
	pageBytes    = 128 << 10
	pageCount    = 200
	maxSequence  = 9007199254740991
)

var uuidPattern = regexp.MustCompile(`^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$`)
var tokenPattern = regexp.MustCompile(`^[A-Za-z0-9_-]{43,128}$`)
var errInvalid = errors.New("invalid sync operation")

type Operation struct {
	Version  int              `json:"version"`
	ID       string           `json:"id"`
	Actor    string           `json:"actor"`
	Sequence int64            `json:"sequence"`
	Context  map[string]int64 `json:"context"`
	Entity   string           `json:"entity"`
	Field    string           `json:"field"`
	Value    map[string]any   `json:"value"`
}

// Allow only the portable fields understood by both existing sync engines.
// In particular, arbitrary metadata, file paths, bookmarks and media URLs are rejected.
func validOperation(op Operation) bool {
	if op.Version != 1 || !uuidPattern.MatchString(op.ID) || !uuidPattern.MatchString(op.Actor) ||
		op.Sequence <= 0 || op.Sequence >= maxSequence || op.Context == nil || len(op.Context) > 64 ||
		op.Context[op.Actor] != op.Sequence-1 || strings.IndexFunc(op.Entity, func(r rune) bool { return r < 32 }) >= 0 {
		return false
	}
	for a, n := range op.Context {
		if !uuidPattern.MatchString(a) || n < 0 || n >= maxSequence {
			return false
		}
	}
	if len(op.Value) != 1 {
		return false
	}
	if strings.HasPrefix(op.Entity, "playlist:") && len(op.Entity) > 9 && len(op.Entity) <= 512 {
		switch op.Field {
		case "title":
			s, ok := op.Value["text"].(string)
			return ok && len(s) > 0 && len(s) <= 4096
		case "order":
			a, ok := op.Value["order"].([]any)
			if !ok || len(a) > 10000 {
				return false
			}
			seen := map[string]bool{}
			for _, v := range a {
				s, ok := v.(string)
				if !ok || !uuidPattern.MatchString(s) || seen[s] {
					return false
				}
				seen[s] = true
			}
			return true
		default:
			_, ok := op.Value["flag"].(bool)
			return ok && (op.Field == "deleted" || strings.HasPrefix(op.Field, "entry:") && uuidPattern.MatchString(op.Field[6:]))
		}
	}
	if strings.HasPrefix(op.Entity, "song:") && uuidPattern.MatchString(op.Entity[5:]) {
		if op.Field == "liked" {
			_, ok := op.Value["flag"].(bool)
			return ok
		}
		s, ok := op.Value["source"].(map[string]any)
		if !ok || !keys(s, "songID", "track") || s["songID"] != op.Entity[5:] {
			return false
		}
		t, ok := s["track"].(map[string]any)
		if !ok || !keys(t, "id", "bvid", "cid", "title", "artist", "coverURL", "duration", "source") ||
			t["source"] != "bilibili" || !stringField(t, "title") || !stringField(t, "artist") {
			return false
		}
		bvid, ok := t["bvid"].(string)
		if !ok || bvid == "" || strings.ContainsAny(bvid, "/:") {
			return false
		}
		id, ok := t["id"].(string)
		if !ok {
			return false
		}
		duration, ok := t["duration"].(float64)
		if !ok || !finite(duration) || duration < 0 {
			return false
		}
		part := "video"
		if raw, found := t["cid"]; found {
			cid, ok := raw.(float64)
			if !ok || !finite(cid) || cid < 0 || cid >= maxSequence || cid != math.Trunc(cid) {
				return false
			}
			b, _ := json.Marshal(int64(cid))
			part = string(b)
		}
		if id != "bilibili:"+bvid+":video" && id != "bilibili:"+bvid+":"+part {
			return false
		}
		if raw, found := t["coverURL"]; found {
			s, ok := raw.(string)
			if !ok {
				return false
			}
			u, err := url.Parse(s)
			if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
				return false
			}
		}
		return op.Field == "source" || op.Field == "archive:"+id
	}
	if strings.HasPrefix(op.Entity, "source:bilibili:") && op.Field == "lyrics" {
		l, ok := op.Value["lyrics"].(map[string]any)
		if !ok || !keys(l, "lines", "source", "offset") || !stringField(l, "source") || !numberField(l, "offset") {
			return false
		}
		lines, ok := l["lines"].([]any)
		if !ok {
			return false
		}
		for _, raw := range lines {
			line, ok := raw.(map[string]any)
			if !ok || !keys(line, "start", "end", "text", "words", "translation", "romanization") || !timedText(line) {
				return false
			}
			for _, field := range []string{"translation", "romanization"} {
				if v, found := line[field]; found {
					if _, ok := v.(string); !ok {
						return false
					}
				}
			}
			words, ok := line["words"].([]any)
			if !ok {
				return false
			}
			for _, raw := range words {
				word, ok := raw.(map[string]any)
				if !ok || !keys(word, "start", "end", "text") || !timedText(word) {
					return false
				}
			}
		}
		return true
	}
	return false
}

func keys(m map[string]any, fields ...string) bool {
	for k := range m {
		found := false
		for _, f := range fields {
			if k == f {
				found = true
				break
			}
		}
		if !found {
			return false
		}
	}
	return true
}
func stringField(m map[string]any, key string) bool { _, ok := m[key].(string); return ok }
func numberField(m map[string]any, key string) bool {
	n, ok := m[key].(float64)
	return ok && finite(n)
}
func finite(n float64) bool { return !math.IsNaN(n) && !math.IsInf(n, 0) }
func timedText(m map[string]any) bool {
	return stringField(m, "text") && numberField(m, "start") && numberField(m, "end")
}
