package slot

import (
	"context"
	"errors"
	"testing"
	"time"
)

func full(n int) chan struct{} {
	c := make(chan struct{}, n)
	for range n {
		c <- struct{}{}
	}
	return c
}

// A free slot is taken at once and given back by release.
func TestAcquireTakesAFreeSlot(t *testing.T) {
	slots := make(chan struct{}, 2)
	release, err := Acquire(context.Background(), slots, time.Second)
	if err != nil {
		t.Fatalf("Acquire: %v", err)
	}
	if len(slots) != 1 {
		t.Fatalf("len(slots) = %d, want 1", len(slots))
	}
	release()
	if len(slots) != 0 {
		t.Fatalf("len(slots) after release = %d, want 0", len(slots))
	}
}

// A full channel answers ErrNoSlot once the wait is over and takes nothing.
func TestAcquireGivesUpAfterTheWait(t *testing.T) {
	slots := full(2)
	start := time.Now()
	release, err := Acquire(context.Background(), slots, 50*time.Millisecond)
	elapsed := time.Since(start)
	if !errors.Is(err, ErrNoSlot) || release != nil {
		t.Fatalf("Acquire = %v, %v; want ErrNoSlot and no release", release != nil, err)
	}
	if elapsed < 50*time.Millisecond || elapsed > 2*time.Second {
		t.Errorf("waited %v, want about 50ms", elapsed)
	}
	if len(slots) != 2 {
		t.Errorf("len(slots) = %d, want 2", len(slots))
	}
}

// A slot that frees during the wait is taken.
func TestAcquireTakesASlotThatFreesInTime(t *testing.T) {
	slots := full(1)
	go func() {
		time.Sleep(100 * time.Millisecond)
		<-slots
	}()
	release, err := Acquire(context.Background(), slots, 10*time.Second)
	if err != nil {
		t.Fatalf("Acquire: %v", err)
	}
	if len(slots) != 1 {
		t.Fatalf("len(slots) = %d, want 1", len(slots))
	}
	release()
	if len(slots) != 0 {
		t.Fatalf("len(slots) after release = %d, want 0", len(slots))
	}
}

// An ended context wins over a free slot, and no slot is taken.
func TestAcquireRefusesAnEndedContext(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	slots := make(chan struct{}, 1)
	release, err := Acquire(ctx, slots, time.Second)
	if !errors.Is(err, context.Canceled) || release != nil {
		t.Fatalf("Acquire = %v, %v; want context.Canceled and no release", release != nil, err)
	}
	if len(slots) != 0 {
		t.Errorf("len(slots) = %d, want 0", len(slots))
	}
}

// A context that ends while waiting stops the wait at once.
func TestAcquireStopsWhenTheContextEnds(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	slots := full(1)
	start := time.Now()
	release, err := Acquire(ctx, slots, 10*time.Second)
	if !errors.Is(err, context.DeadlineExceeded) || release != nil {
		t.Fatalf("Acquire = %v, %v; want DeadlineExceeded and no release", release != nil, err)
	}
	if time.Since(start) > 2*time.Second {
		t.Errorf("waited %v, want about 50ms", time.Since(start))
	}
	if len(slots) != 1 {
		t.Errorf("len(slots) = %d, want 1", len(slots))
	}
}
