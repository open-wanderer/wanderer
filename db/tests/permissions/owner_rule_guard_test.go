package permissions_test

import (
	"strings"
	"testing"

	"github.com/ganigeorgiev/fexpr"
	"github.com/pocketbase/pocketbase/core"
)

const authID = "@request.auth.id"

// hasUnguardedOwnerCheck reports whether the rule compares the auth id with a
// field in a branch that does not also require a non-empty auth id. Record ids
// are never empty, so comparing against `id` needs no guard.
func hasUnguardedOwnerCheck(groups []fexpr.ExprGroup, guarded bool) bool {
	for start := 0; start < len(groups); {
		end := start + 1
		for end < len(groups) && groups[end].Join == fexpr.JoinAnd {
			end++
		}
		branch := groups[start:end]
		start = end

		branchGuarded := guarded
		for _, group := range branch {
			if expr, ok := group.Item.(fexpr.Expr); ok &&
				expr.Left.Literal == authID && expr.Op == fexpr.SignNeq &&
				expr.Right.Type == fexpr.TokenText && expr.Right.Literal == "" {
				branchGuarded = true
			}
		}
		for _, group := range branch {
			switch item := group.Item.(type) {
			case []fexpr.ExprGroup:
				if hasUnguardedOwnerCheck(item, branchGuarded) {
					return true
				}
			case fexpr.Expr:
				if item.Op != fexpr.SignEq && item.Op != fexpr.SignAnyEq {
					continue
				}
				other := ""
				switch authID {
				case item.Left.Literal:
					other = item.Right.Literal
				case item.Right.Literal:
					other = item.Left.Literal
				default:
					continue
				}
				if other != "id" && !branchGuarded {
					return true
				}
			}
		}
	}
	return false
}

func TestHasUnguardedOwnerCheck(t *testing.T) {
	for rule, want := range map[string]bool{
		`@request.auth.id = author.user`:                                                           true,
		`@request.auth.id != "" && @request.auth.id = author.user`:                                 false,
		`@request.auth.id != "" && (author.user = @request.auth.id || x.user ?= @request.auth.id)`: false,
		`(@request.auth.id != "" && a.user = @request.auth.id) || b.user = @request.auth.id`:       true,
		`public = true || a.user ?= @request.auth.id`:                                              true,
		`id = @request.auth.id`:                                                                    false,
		`public = true`:                                                                            false,
	} {
		groups, err := fexpr.Parse(rule)
		if err != nil {
			t.Fatalf("%s: %v", rule, err)
		}
		if got := hasUnguardedOwnerCheck(groups, false); got != want {
			t.Errorf("%s: unguarded = %v; want %v", rule, got, want)
		}
	}
}

func TestOwnerRulesRequireAuthentication(t *testing.T) {
	// profile_feed only contains public trails and lists.
	allowed := map[string]bool{"profile_feed.list": true}

	app := newRulesTestApp(t)
	collections, err := app.FindAllCollections()
	if err != nil {
		t.Fatal(err)
	}
	checked := 0
	for _, collection := range collections {
		if collection.System {
			continue
		}
		for name, rule := range map[string]*string{
			"list": collection.ListRule, "view": collection.ViewRule, "create": collection.CreateRule,
			"update": collection.UpdateRule, "delete": collection.DeleteRule,
		} {
			key := collection.Name + "." + name
			if rule == nil || !strings.Contains(*rule, authID) || allowed[key] {
				continue
			}
			groups, err := fexpr.Parse(*rule)
			if err != nil {
				t.Fatalf("parse %s: %v", key, err)
			}
			checked++
			if hasUnguardedOwnerCheck(groups, false) {
				t.Errorf("%s matches an anonymous request when the owner is empty: %s", key, *rule)
			}
		}
	}
	if checked == 0 {
		t.Fatal("no owner rules checked")
	}
}

func TestNotificationsOfRemoteActorsAreNotPublic(t *testing.T) {
	app := newRulesTestApp(t)
	owner := saveRulesTestRecord(t, app, "users", map[string]any{
		"username": "owner", "password": "test-password", "email": "owner@example.com",
	})
	newActor := func(name, user string) *core.Record {
		t.Helper()
		return saveRulesTestRecord(t, app, "activitypub_actors", map[string]any{
			"username": name, "preferred_username": name, "domain": "example.com",
			"user": user, "is_local": user != "", "public_key": "test-key",
			"iri": "https://example.com/" + name, "inbox": "https://example.com/" + name + "/inbox",
		})
	}
	local, remote := newActor("owner", owner.Id), newActor("remote", "")
	newNotification := func(recipient *core.Record) *core.Record {
		t.Helper()
		return saveRulesTestRecord(t, app, "notifications", map[string]any{
			"type": "trail_comment", "recipient": recipient.Id, "author": local.Id,
		})
	}
	localNotification, remoteNotification := newNotification(local), newNotification(remote)

	for _, test := range []struct {
		name   string
		record *core.Record
		auth   *core.Record
		want   bool
	}{
		{"anonymous cannot read a remote actor's", remoteNotification, nil, false},
		{"anonymous cannot read a local user's", localNotification, nil, false},
		{"another user cannot read a remote actor's", remoteNotification, owner, false},
		{"the recipient reads their own", localNotification, owner, true},
	} {
		t.Run(test.name, func(t *testing.T) {
			collection := test.record.Collection()
			for name, rule := range map[string]*string{"list": collection.ListRule, "view": collection.ViewRule} {
				got, err := app.CanAccessRecord(test.record, &core.RequestInfo{Method: "GET", Auth: test.auth}, rule)
				if err != nil {
					t.Fatal(err)
				}
				if got != test.want {
					t.Errorf("%s access = %v; want %v", name, got, test.want)
				}
			}
		})
	}
}
