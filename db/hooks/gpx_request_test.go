package hooks

import (
	"testing"

	"github.com/pocketbase/pocketbase/core"
)

func TestRequestSets(t *testing.T) {
	table := []struct {
		name string
		info *core.RequestInfo
		want bool
	}{
		{"plain key", &core.RequestInfo{Body: map[string]any{"duration": 5400}}, true},
		{"explicit null", &core.RequestInfo{Body: map[string]any{"duration": nil}}, true},
		{"increment modifier", &core.RequestInfo{Body: map[string]any{"duration+": 60}}, true},
		{"decrement modifier", &core.RequestInfo{Body: map[string]any{"duration-": 60}}, true},
		{"unrelated key", &core.RequestInfo{Body: map[string]any{"moving_duration": 5}}, false},
		{"prefix modifier is for arrays only", &core.RequestInfo{Body: map[string]any{"+duration": 1}}, false},
		{"empty body", &core.RequestInfo{Body: map[string]any{}}, false},
		{"nil body", &core.RequestInfo{}, false},
		{"nil info", nil, false},
	}
	for _, row := range table {
		if got := requestSets(row.info, "duration"); got != row.want {
			t.Errorf("%s: requestSets = %v, want %v", row.name, got, row.want)
		}
	}
}
