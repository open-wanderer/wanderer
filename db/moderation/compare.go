package moderation

import (
	"fmt"
	"reflect"
	"strings"
)

// Field is one value of a case. The value is text, a number, a flag or a list
// of text, never markup.
type Field struct {
	Key   string `json:"key"`
	Value any    `json:"value"`
}

// shownKeys are the fields of each kind in the order the page shows them.
var shownKeys = map[string][]string{
	"trail": {"name", "description", "location", "category", "difficulty", "tags", "distance", "elevation_gain",
		"elevation_loss", "duration", "date", "public", "waypoints", "photos", "gpx"},
	"list":       {"name", "description", "public", "trail_count", "avatar"},
	"summit_log": {"date", "text", "distance", "elevation_gain", "elevation_loss", "duration", "public", "photos", "gpx", "parent"},
	"comment":    {"text", "parent", "created"},
	"actor":      {"username", "handle", "summary", "avatar"},
}

// comparedKeys are the fields whose change a report shows. What the content
// does not say about itself is left out: where it is, who owns it, when the
// copy was made, which trails a list holds, and what its parent is called.
var comparedKeys = map[string][]string{
	"trail": {"name", "description", "location", "category", "difficulty", "tags", "distance", "elevation_gain",
		"elevation_loss", "duration", "date", "public", "waypoints", "photos", "gpx"},
	"list":       {"name", "description", "public", "trail_count", "avatar"},
	"summit_log": {"date", "text", "distance", "elevation_gain", "elevation_loss", "duration", "public", "photos", "gpx"},
	"comment":    {"text"},
	"actor":      {"username", "summary", "avatar"},
}

// markupKeys hold stored markup; the others hold plain values.
var markupKeys = map[string]bool{"description": true, "text": true, "summary": true}

// truncationPaths names, per field, the paths a snapshot lists in "truncated"
// that cut the field's value.
var truncationPaths = map[string][]string{
	"name": {"name"}, "description": {"description"}, "location": {"location"}, "category": {"category"},
	"tags": {"tags"}, "waypoints": {"waypoints"}, "text": {"text"}, "summary": {"summary"},
	"username": {"username"}, "avatar": {"files.avatar"}, "parent": {"parent"},
}

// alwaysShown are the fields that appear even when they are empty.
var alwaysShown = map[string]bool{"name": true, "text": true, "username": true, "public": true, "trail_count": true}

// comparison is what differs between a saved copy and the content now.
type comparison struct {
	Changed    []Field
	MarkupOnly []string
	TooLong    []string
}

func (c comparison) differs() bool {
	return len(c.Changed) > 0 || len(c.MarkupOnly) > 0 || len(c.TooLong) > 0
}

// snapshotFields turns a snapshot into the fields the page shows, in order, as
// plain text. Fields without a value are left out.
func snapshotFields(kind string, snapshot map[string]any) []Field {
	fields := []Field{}
	for _, key := range shownKeys[kind] {
		_, shown := snapshotValue(key, snapshot)
		if alwaysShown[key] || !isEmpty(shown) {
			fields = append(fields, Field{Key: key, Value: shown})
		}
	}
	return fields
}

// compareSnapshot compares the stored values of a saved copy with the current
// ones. Stored markup is compared as it is, so a changed link target counts.
func compareSnapshot(kind string, stored, current map[string]any) comparison {
	result := comparison{Changed: []Field{}, MarkupOnly: []string{}, TooLong: []string{}}
	cut := append(truncatedPaths(stored), truncatedPaths(current)...)
	for _, key := range comparedKeys[kind] {
		oldRaw, oldShown := snapshotValue(key, stored)
		newRaw, _ := snapshotValue(key, current)
		if reflect.DeepEqual(oldRaw, newRaw) {
			continue
		}
		switch {
		case isTruncated(key, cut):
			result.TooLong = append(result.TooLong, key)
		case (markupKeys[key] || key == "waypoints") && sameWording(key, stored, current):
			result.MarkupOnly = append(result.MarkupOnly, key)
		default:
			result.Changed = append(result.Changed, Field{Key: key, Value: oldShown})
		}
	}
	return result
}

// sameWording tells whether two copies of a field read the same once markup and
// link targets are left out.
func sameWording(key string, stored, current map[string]any) bool {
	_, oldShown := snapshotValues(key, stored, false)
	_, newShown := snapshotValues(key, current, false)
	return reflect.DeepEqual(oldShown, newShown)
}

func truncatedPaths(snapshot map[string]any) []string {
	return stringList(snapshot["truncated"])
}

func isTruncated(key string, paths []string) bool {
	for _, wanted := range truncationPaths[key] {
		for _, path := range paths {
			if path == wanted || strings.HasPrefix(path, wanted+".") {
				return true
			}
		}
	}
	return false
}

// snapshotValue reads one field of a snapshot. raw is what two copies are
// compared by, shown is what the page displays.
func snapshotValue(key string, snapshot map[string]any) (raw, shown any) {
	return snapshotValues(key, snapshot, true)
}

// snapshotValues is snapshotValue; without targets the shown text names a link
// by its label only.
func snapshotValues(key string, snapshot map[string]any, targets bool) (raw, shown any) {
	files, _ := snapshot["files"].(map[string]any)
	switch key {
	case "description", "text", "summary":
		text := textOf(snapshot[key])
		return text, renderText(text, targets)
	case "tags":
		tags := stringList(snapshot[key])
		return tags, tags
	case "distance", "elevation_gain", "elevation_loss", "duration", "trail_count":
		number, _ := snapshot[key].(float64)
		return number, number
	case "public":
		flag, _ := snapshot[key].(bool)
		return flag, flag
	case "photos":
		names := stringList(files["photos"])
		return names, float64(len(names))
	case "avatar":
		name := textOf(files["avatar"])
		if name == "" {
			return name, float64(0)
		}
		return name, float64(1)
	case "gpx":
		gpx, _ := files["gpx"].(map[string]any)
		if gpx == nil {
			return "", ""
		}
		name := textOf(gpx["name"])
		missing, _ := gpx["missing"].(bool)
		return fmt.Sprintf("%s\x00%s\x00%t", name, textOf(gpx["sha256"]), missing), name
	case "waypoints":
		return waypointValue(snapshot, targets)
	case "parent":
		parent, _ := snapshot["parent"].(map[string]any)
		return textOf(parent["name"]), textOf(parent["name"])
	case "handle":
		author, _ := snapshot["author"].(map[string]any)
		return textOf(author["handle"]), textOf(author["handle"])
	default:
		text := textOf(snapshot[key])
		return text, text
	}
}

// waypointValue reads the waypoints of a trail: the number first, then a line
// per waypoint that has a name or a description. Where a waypoint lies is not
// part of it.
func waypointValue(snapshot map[string]any, targets bool) (raw, shown any) {
	count, _ := snapshot["waypoint_count"].(float64)
	items, _ := snapshot["waypoints"].([]any)
	if count == 0 && len(items) == 0 {
		return "", ""
	}
	rawLines := []string{fmt.Sprintf("%d", int(count))}
	shownLines := []string{fmt.Sprintf("%d", int(count))}
	for _, item := range items {
		waypoint, _ := item.(map[string]any)
		name, description := textOf(waypoint["name"]), textOf(waypoint["description"])
		rawLines = append(rawLines, name+"\x00"+description)
		plain := strings.Join(strings.Fields(renderText(description, targets)), " ")
		switch {
		case name != "" && plain != "":
			shownLines = append(shownLines, name+": "+plain)
		case name != "":
			shownLines = append(shownLines, name)
		case plain != "":
			shownLines = append(shownLines, plain)
		}
	}
	return strings.Join(rawLines, "\n"), strings.Join(shownLines, "\n")
}

func textOf(value any) string {
	text, _ := value.(string)
	return text
}

func stringList(value any) []string {
	items, _ := value.([]any)
	list := make([]string, 0, len(items))
	for _, item := range items {
		if text, ok := item.(string); ok {
			list = append(list, text)
		}
	}
	return list
}

func isEmpty(value any) bool {
	switch typed := value.(type) {
	case nil:
		return true
	case string:
		return typed == ""
	case float64:
		return typed == 0
	case []string:
		return len(typed) == 0
	}
	return false
}
