package suspension

import (
	"github.com/pocketbase/pocketbase/apis"
	"github.com/pocketbase/pocketbase/core"
)

// closeConnections ends every live connection that was opened with the
// session of a user. A connection keeps the auth record it was opened with and
// goes on delivering events evaluated against it, so a suspension has to end
// it. The client has to subscribe again after the suspension is lifted.
func closeConnections(app core.App, userID string) {
	broker := app.SubscriptionsBroker()
	for id, client := range broker.Clients() {
		auth, _ := client.Get(apis.RealtimeClientAuthKey).(*core.Record)
		if auth == nil || auth.Collection().Name != "users" || auth.Id != userID {
			continue
		}
		client.Discard()
		broker.Unregister(id)
	}
}
