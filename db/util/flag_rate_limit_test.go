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

func TestInboxRateLimiterBudgets(t *testing.T) {
	t.Cleanup(ReplaceInboxRateLimitersForTesting())
	for _, tc := range []struct {
		name    string
		limiter *RateLimiter
		max     int
	}{
		{"all Flags", FlagTotalRateLimiter, 200},
		{"Blocks of one server", BlockRateLimiter, 100},
		{"all Blocks", BlockTotalRateLimiter, 1000},
	} {
		if !tc.limiter.retainWindow || tc.limiter.window != time.Hour {
			t.Fatalf("%s: the limiter does not keep an hour of claims", tc.name)
		}
		for i := 1; i <= tc.max; i++ {
			if err := tc.limiter.CheckRateLimit(TotalRateLimitKey, TotalRateLimitKey); err != nil {
				t.Fatalf("%s: call %d refused: %v", tc.name, i, err)
			}
		}
		if err := tc.limiter.CheckRateLimit(TotalRateLimitKey, TotalRateLimitKey); !errors.Is(err, ErrRateLimited) {
			t.Fatalf("%s: call %d = %v, want the rate limit", tc.name, tc.max+1, err)
		}
	}
}
