// Package slot limits how many callers run a piece of work at once. The
// capacity of a buffered channel is the limit.
package slot

import (
	"context"
	"errors"
	"time"
)

// ErrNoSlot means no slot came free within the wait.
var ErrNoSlot = errors.New("no slot came free in time")

// Acquire waits for a free slot on slots, for at most wait and not past the end
// of ctx. The returned release frees the slot on the channel that was passed in
// and must be called exactly once. No slot is taken on any error path.
func Acquire(ctx context.Context, slots chan struct{}, wait time.Duration) (release func(), err error) {
	// A select with both a free slot and a finished context ready picks at
	// random, so an ended context is checked first.
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	timer := time.NewTimer(wait)
	defer timer.Stop()
	select {
	case slots <- struct{}{}:
		return func() { <-slots }, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-timer.C:
		return nil, ErrNoSlot
	}
}
