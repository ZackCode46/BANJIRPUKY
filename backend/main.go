package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"log"
	"net/http"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	"cloud.google.com/go/firestore"
	firebase "firebase.google.com/go/v4"
	"firebase.google.com/go/v4/auth"
)

const offlineAfter = 30 * time.Second

type server struct {
	db        *firestore.Client
	auth      *auth.Client
	deviceKey string
	admins    []string

	mu         sync.RWMutex
	cfg        Config
	level      float64
	sensorOK   bool
	lastSeen   time.Time
	recent     []Sample // data mentah, untuk prediksi
	history    []Sample // 1 data per menit, maksimal 120
	lastStatus string
}

func reply(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

func fail(w http.ResponseWriter, code int, msg string) {
	reply(w, code, map[string]string{"error": msg})
}

// user memeriksa ID token Firebase dan meneruskan UID ke handler.
func (s *server) user(next func(http.ResponseWriter, *http.Request, string)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok {
			fail(w, 401, "belum login")
			return
		}
		tok, err := s.auth.VerifyIDToken(r.Context(), raw)
		if err != nil {
			fail(w, 401, "token tidak valid")
			return
		}
		next(w, r, tok.UID)
	}
}

func (s *server) ingest(w http.ResponseWriter, r *http.Request) {
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Device-Key")), []byte(s.deviceKey)) != 1 {
		fail(w, 401, "device key salah")
		return
	}
	var in struct {
		Distance *float64 `json:"distance"` // cm, null jika sensor error
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&in); err != nil {
		fail(w, 400, "JSON tidak valid")
		return
	}

	now := time.Now()
	var save *Sample

	s.mu.Lock()
	s.lastSeen = now
	s.sensorOK = in.Distance != nil && *in.Distance > 0 && *in.Distance <= 600
	if s.sensorOK {
		s.level = max(0, s.cfg.SensorHeight-*in.Distance)
		smp := Sample{s.level, now}
		s.recent = append(s.recent, smp)
		for len(s.recent) > 0 && now.Sub(s.recent[0].Time) > 5*time.Minute {
			s.recent = s.recent[1:]
		}
		st := status(s.level, s.cfg)
		n := len(s.history)
		// simpan tiap menit atau saat status berubah, supaya hemat kuota
		if n == 0 || now.Sub(s.history[n-1].Time) >= time.Minute || st != s.lastStatus {
			s.history = append(s.history, smp)
			if len(s.history) > 120 {
				s.history = s.history[1:]
			}
			save = &smp
		}
		s.lastStatus = st
	}
	cfg := s.cfg
	s.mu.Unlock()

	if save != nil {
		if _, _, err := s.db.Collection("history").Add(r.Context(), save); err != nil {
			log.Println("simpan history:", err)
		}
	}
	reply(w, 200, cfg) // ESP32 ikut memakai batas terbaru
}

func (s *server) state(w http.ResponseWriter, _ *http.Request, uid string) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	now := time.Now()
	online := now.Sub(s.lastSeen) < offlineAfter
	out := map[string]any{
		"online": online, "status": "OFFLINE", "level": nil,
		"ratePerMin": nil, "etaMinutes": nil,
		"config": s.cfg, "history": append([]Sample{}, s.history...),
		"isAdmin": slices.Contains(s.admins, uid),
	}
	if online && !s.sensorOK {
		out["status"] = "ERROR"
	}
	if online && s.sensorOK {
		out["status"] = status(s.level, s.cfg)
		out["level"] = s.level
		if rate, ok := trend(s.recent, now); ok {
			out["ratePerMin"] = rate
			if rate > 0.1 && s.level < s.cfg.Bahaya {
				out["etaMinutes"] = (s.cfg.Bahaya - s.level) / rate
			}
		}
	}
	reply(w, 200, out)
}

func (s *server) setConfig(w http.ResponseWriter, r *http.Request, uid string) {
	if !slices.Contains(s.admins, uid) {
		fail(w, 403, "hanya admin")
		return
	}
	var c Config
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&c); err != nil || !c.Valid() {
		fail(w, 400, "syarat: 0 < siaga < bahaya < tinggi sensor <= 600")
		return
	}
	if _, err := s.db.Collection("settings").Doc("config").Set(r.Context(), c); err != nil {
		fail(w, 500, "gagal menyimpan")
		return
	}
	s.mu.Lock()
	s.cfg = c
	s.recent = nil
	s.mu.Unlock()
	reply(w, 200, c)
}

func (s *server) load(ctx context.Context) {
	if doc, err := s.db.Collection("settings").Doc("config").Get(ctx); err == nil {
		var c Config
		if doc.DataTo(&c) == nil && c.Valid() {
			s.cfg = c
		}
	}
	docs, err := s.db.Collection("history").OrderBy("time", firestore.Desc).Limit(120).Documents(ctx).GetAll()
	if err != nil {
		log.Println("muat history:", err)
		return
	}
	for i := len(docs) - 1; i >= 0; i-- {
		var smp Sample
		if docs[i].DataTo(&smp) == nil {
			s.history = append(s.history, smp)
		}
	}
}

func main() {
	ctx := context.Background()
	key := os.Getenv("DEVICE_KEY")
	if len(key) < 16 {
		log.Fatal("DEVICE_KEY wajib diisi, minimal 16 karakter")
	}
	// memakai GOOGLE_APPLICATION_CREDENTIALS (file service account)
	app, err := firebase.NewApp(ctx, nil)
	if err != nil {
		log.Fatal(err)
	}
	db, err := app.Firestore(ctx)
	if err != nil {
		log.Fatal(err)
	}
	ac, err := app.Auth(ctx)
	if err != nil {
		log.Fatal(err)
	}
	s := &server{
		db: db, auth: ac, deviceKey: key,
		admins: strings.Split(os.Getenv("ADMIN_UIDS"), ","),
		cfg:    Config{SensorHeight: 100, Siaga: 40, Bahaya: 70},
	}
	s.load(ctx)

	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/ingest", s.ingest)
	mux.HandleFunc("GET /api/state", s.user(s.state))
	mux.HandleFunc("PUT /api/config", s.user(s.setConfig))

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	log.Println("server jalan di :" + port)
	srv := &http.Server{Addr: ":" + port, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	log.Fatal(srv.ListenAndServe())
}
