package moderation

import "sync"

// lockEntry is the lock of one object and the number of requests that hold or
// wait for it.
type lockEntry struct {
	mu      sync.Mutex
	holders int
}

var targetLocks = struct {
	mu      sync.Mutex
	entries map[string]*lockEntry
}{entries: map[string]*lockEntry{}}

// lockTarget serialises everything that deletes or restores one object of this
// process and returns the function that releases it. An entry exists only
// while somebody holds or waits for it.
func lockTarget(kind, iri string) (unlock func()) {
	key := kind + "\x00" + iri

	targetLocks.mu.Lock()
	entry := targetLocks.entries[key]
	if entry == nil {
		entry = &lockEntry{}
		targetLocks.entries[key] = entry
	}
	entry.holders++
	targetLocks.mu.Unlock()

	entry.mu.Lock()
	return func() {
		entry.mu.Unlock()
		targetLocks.mu.Lock()
		entry.holders--
		if entry.holders == 0 {
			delete(targetLocks.entries, key)
		}
		targetLocks.mu.Unlock()
	}
}
