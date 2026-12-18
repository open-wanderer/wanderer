package util

import (
	"errors"
	"testing"
	"time"
)

func TestFlagRateLimiterConfig(t *testing.T) {
	limiter := NewFlagRateLimiter()
	if !limiter.retainWindow {
		t.Fatal("the limiter clears its claims on maintenance instead of keeping the hour")
	}
	for i := 1; i <= 10; i++ {
		if err := limiter.CheckRateLimit("b.example", "b.example"); err != nil {
			t.Fatalf("call %d refused: %v", i, err)
		}
	}
	if err := limiter.CheckRateLimit("b.example", "b.example"); !errors.Is(err, ErrRateLimited) {
		t.Fatalf("call 11 = %v, want the rate limit", err)
	}
	limiter.maintain(time.Now().Add(30 * time.Minute))
	if err := limiter.CheckRateLimit("b.example", "b.example"); !errors.Is(err, ErrRateLimited) {
		t.Fatalf("after maintenance inside the hour: %v, want the rate limit", err)
	}
	if err := limiter.CheckRateLimit("c.example", "c.example"); err != nil {
		t.Fatalf("another identifier refused: %v", err)
	}
}
