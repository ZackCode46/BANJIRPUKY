package main

import "time"

type Sample struct {
	Level float64   `json:"level" firestore:"level"`
	Time  time.Time `json:"time" firestore:"time"`
}

type Config struct {
	SensorHeight float64 `json:"sensorHeight" firestore:"sensorHeight"`
	Siaga        float64 `json:"siaga" firestore:"siaga"`
	Bahaya       float64 `json:"bahaya" firestore:"bahaya"`
}

func (c Config) Valid() bool {
	return c.Siaga > 0 && c.Bahaya > c.Siaga && c.SensorHeight > c.Bahaya && c.SensorHeight <= 600
}

func status(level float64, c Config) string {
	switch {
	case level >= c.Bahaya:
		return "BAHAYA"
	case level >= c.Siaga:
		return "SIAGA"
	}
	return "AMAN"
}

// trend menghitung laju kenaikan air (cm/menit) dengan regresi linear
// pada data 5 menit terakhir.
func trend(samples []Sample, now time.Time) (float64, bool) {
	var n, sx, sy, sxx, sxy float64
	var first, last time.Time
	for _, s := range samples {
		if now.Sub(s.Time) > 5*time.Minute {
			continue
		}
		if first.IsZero() {
			first = s.Time
		}
		last = s.Time
		x, y := s.Time.Sub(first).Minutes(), s.Level
		n, sx, sy, sxx, sxy = n+1, sx+x, sy+y, sxx+x*x, sxy+x*y
	}
	den := n*sxx - sx*sx
	if n < 5 || last.Sub(first) < time.Minute || den == 0 {
		return 0, false
	}
	return (n*sxy - sx*sy) / den, true
}
