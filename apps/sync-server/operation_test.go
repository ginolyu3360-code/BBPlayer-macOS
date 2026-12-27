package syncserver

import (
	"encoding/json"
	"strings"
	"testing"
)

// The portable wire schema can be exercised without loading the SQLite driver.
func TestPortableOperationValidation(t *testing.T) {
	const actor = "00000000-0000-0000-0000-000000000001"
	const id = "00000000-0000-0000-0000-000000000101"
	base := Operation{Version: 1, ID: id, Actor: actor, Sequence: 1, Context: map[string]int64{}, Entity: "playlist:fixture", Field: "title", Value: map[string]any{"text": "Fixture"}}
	for _, tc := range []struct {
		name string
		edit func(*Operation)
		want bool
	}{
		{"valid title", func(*Operation) {}, true},
		{"oversized title", func(o *Operation) { o.Value = map[string]any{"text": strings.Repeat("x", 4097)} }, false},
		{"invalid actor sequence", func(o *Operation) { o.Sequence = 2 }, false},
		{"nonportable field", func(o *Operation) { o.Field = "credentials" }, false},
		{"valid large lyric", func(o *Operation) {
			o.Entity, o.Field = "source:bilibili:fixture:video", "lyrics"
			o.Value = map[string]any{"lyrics": map[string]any{"source": "manual", "offset": float64(0), "lines": []any{map[string]any{"start": float64(0), "end": float64(1), "text": strings.Repeat("x", 140*1024), "words": []any{}}}}}
		}, true},
		{"local file path", func(o *Operation) {
			o.Entity, o.Field = "song:00000000-0000-0000-0000-000000000011", "source"
			o.Value = map[string]any{"source": map[string]any{"songID": strings.TrimPrefix(o.Entity, "song:"), "track": map[string]any{"id": "bilibili:fixture:video", "bvid": "fixture", "title": "Fixture", "artist": "", "duration": float64(1), "source": "bilibili", "localFileURL": "file:///fixture"}}}
		}, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			op := base
			tc.edit(&op)
			data, err := json.Marshal(op)
			if err != nil {
				t.Fatal(err)
			}
			var decoded Operation
			if err := json.Unmarshal(data, &decoded); err != nil {
				t.Fatal(err)
			}
			if got := validOperation(decoded); got != tc.want {
				t.Fatalf("validOperation = %t, want %t", got, tc.want)
			}
		})
	}
}
