package host

import (
	"testing"

	"pgregory.net/rapid"
)

func TestCounterRate(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		previous := rapid.Uint64().Draw(t, "previous")
		current := rapid.Uint64().Draw(t, "current")
		seen := rapid.Bool().Draw(t, "seen")
		seconds := rapid.IntRange(0, 60).Draw(t, "seconds")
		unit := rapid.SampledFrom([]float64{1, 512}).Draw(t, "bytesPerUnit")
		got := rate(current, previous, seen, float64(seconds), unit)
		if !seen || seconds == 0 || current < previous {
			if !got.IsNull() {
				t.Fatalf("unknown rate = %v", got)
			}
			return
		}
		want := float64(current-previous) * unit / float64(seconds)
		if n, err := got.Get(); err != nil || n != want {
			t.Fatalf("rate = %v, want %v", got, want)
		}
	})
}
