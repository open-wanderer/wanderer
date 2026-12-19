package util

import "testing"

func TestIRIHasRecordIdentityAcrossOriginChanges(t *testing.T) {
	for _, origin := range []string{"http://localhost:3000", "http://192.0.2.15:3000", "https://old.example", "https://www.old.example/prefix"} {
		for collection, kind := range map[string]string{"trails": "trail", "lists": "list", "summit_logs": "summit-log", "comments": "comment", "waypoints": "waypoint"} {
			if !IRIHasRecordIdentity(origin+"/api/v1/"+kind+"/own-record", collection, "own-record") {
				t.Fatalf("historical identity rejected: %s %s", origin, collection)
			}
		}
	}
	for _, iri := range []string{"https://remote.example/api/v1/trail/remote-id", "https://remote.example/api/v1/list/own-record", "https://remote.example/api/v1/trail/own-record/", "https://user@remote.example/api/v1/trail/own-record", "https://remote.example/api/v1/trail/own-record?x=1", "https://remote.example/api/v1/trail/own-record#fragment", "https://remote.example/api/v1/trail/own%2drecord", "file:///api/v1/trail/own-record", "ftp://remote.example/api/v1/trail/own-record", "//remote.example/api/v1/trail/own-record"} {
		if IRIHasRecordIdentity(iri, "trails", "own-record") {
			t.Fatalf("nonmatching record URL accepted: %s", iri)
		}
	}
	if IRIHasRecordIdentity("https://remote.example/api/v1/trail/own-record", "unknown", "own-record") || IRIHasRecordIdentity("https://remote.example/api/v1/trail/", "trails", "") {
		t.Fatal("unknown collection or empty record identity accepted")
	}
}

func TestInboxBelongsToActor(t *testing.T) {
	const actor = "https://threads.net/ap/users/1"
	for _, tc := range []struct {
		name  string
		iri   string
		inbox string
		want  bool
	}{
		{"same host", "https://social.example/users/a", "https://social.example/users/a/inbox", true},
		{"host case differs", "https://Social.Example/users/a", "https://social.example/inbox", true},
		{"inbox on a subdomain", actor, "https://www.threads.net/ap/users/1/inbox/", true},
		{"inbox on a parent domain", "https://alice.platform.example/actor", "https://platform.example/inbox", false},
		{"inbox on another server", "https://evil.example/users/a", "https://social.example/users/victim/inbox", false},
		{"look-alike suffix", "https://social.example/users/a", "https://evilsocial.example/inbox", false},
		{"other port", "https://social.example/users/a", "https://social.example:8443/inbox", false},
		{"no inbox", "https://social.example/users/a", "", false},
		{"no actor host", "/users/a", "https://social.example/inbox", false},
	} {
		if got := InboxBelongsToActor(tc.iri, tc.inbox); got != tc.want {
			t.Errorf("%s: InboxBelongsToActor(%q, %q) = %v, want %v", tc.name, tc.iri, tc.inbox, got, tc.want)
		}
	}
}
