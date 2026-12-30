package main

import (
	"math"
	"testing"
	"time"
)

func TestStatus(t *testing.T) {
	c := Config{100, 40, 70}
	for level, want := range map[float64]string{39: "AMAN", 40: "SIAGA", 70: "BAHAYA"} {
		if got := status(level, c); got != want {
			t.Errorf("%v: %s, mau %s", level, got, want)
		}
	}
}

func TestTrend(t *testing.T) {
	now := time.Now()
	var s []Sample
	for i := 0; i <= 12; i++ { // naik 2 cm per menit
		s = append(s, Sample{float64(i) * 0.5, now.Add(time.Duration(i-12) * 15 * time.Second)})
	}
	r, ok := trend(s, now)
	if !ok || math.Abs(r-2) > 0.001 {
		t.Fatal(r, ok)
	}
	if _, ok := trend(s[:3], now); ok {
		t.Fatal("data kurang harus ditolak")
	}
}
