// SPDX-License-Identifier: GPL-3.0-or-later
package main

import (
	"crypto/sha256"
	"crypto/subtle"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"html/template"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// dist keeps the latest Android build of the app and serves it, so it can be
// installed, and kept up to date with Obtainium (https://obtainium.imranr.dev),
// from anywhere (as CliffCrack's coordinator does):
//
//	PUT /dist/apk                     upload (Authorization: Bearer UploadToken;
//	                                  X-Version: its version, as in the app)
//	GET /dist/{token}/                a download page, with an Add to Obtainium button
//	GET /dist/{token}/MeleeTactics-{version}.apk
//	                                  the build (any version asked for is the latest:
//	                                  the name only carries it for Obtainium)
//	GET /dist/{token}/obtainium.json  an Obtainium import file
//	GET /dist/{token}/latest.json     the build's version, link, size and sha256
//	GET /{alias}                      a short link to the page (DIST_ALIAS, e.g.
//	                                  "android"): a redirect to /dist/{token}/
//
// And the iOS build, signed ad hoc for the devices on the developer account,
// installed straight from Safari:
//
//	PUT /dist/ipa                     upload (as for the APK; X-Version too)
//	GET /dist/{token}/ios/            an install page
//	GET /dist/{token}/ios/manifest.plist
//	                                  what the itms-services:// link installs from
//	GET /dist/{token}/ios/MeleeTactics.ipa
//	GET /ios                          a short link to the install page
//
// The download link is unlisted, not private: anyone who has {token} can
// fetch the app. Both tokens are required, so a server with either unset
// serves nothing here. The app holds no game data: the player supplies the disc.
type dist struct {
	dir           string // where the build is kept (a volume, on fly.io)
	uploadToken   string
	downloadToken string
	androidID     string
	iosID         string // the iOS bundle id, for the install manifest
	alias         string // a short name for the page's link, or ""
	mu            sync.Mutex
}

type distMeta struct {
	Version  string    `json:"version"`
	Size     int64     `json:"size"`
	SHA256   string    `json:"sha256"`
	Uploaded time.Time `json:"uploaded"`
}

const (
	apkFile     = "MeleeTactics.apk"
	apkMetaFile = "MeleeTactics.apk.json"
	ipaFile     = "MeleeTactics.ipa"
	ipaMetaFile = "MeleeTactics.ipa.json"
	maxAPKBytes = 400 << 20
)

//go:embed dist_icon.png
var distIcon []byte

var versionPattern = regexp.MustCompile(`^[0-9A-Za-z.+-]{1,64}$`)

func (d *dist) enabled() bool { return d.uploadToken != "" && d.downloadToken != "" }

func (d *dist) routes(mux *http.ServeMux) {
	if !d.enabled() {
		return
	}
	mux.HandleFunc("PUT /dist/apk", func(w http.ResponseWriter, r *http.Request) { d.upload(w, r, apkFile, apkMetaFile) })
	mux.HandleFunc("PUT /dist/ipa", func(w http.ResponseWriter, r *http.Request) { d.upload(w, r, ipaFile, ipaMetaFile) })
	mux.HandleFunc("GET /dist/{token}/{$}", d.page)
	mux.HandleFunc("GET /dist/{token}/{file}", d.file)
	mux.HandleFunc("GET /dist/{token}/ios/{$}", d.iosPage)
	mux.HandleFunc("GET /dist/{token}/ios/{file}", d.iosFile)
	ios := func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "/dist/"+d.downloadToken+"/ios/", http.StatusFound)
	}
	mux.HandleFunc("GET /ios", ios)
	mux.HandleFunc("GET /ios/{$}", ios)
	if aliasPattern.MatchString(d.alias) {
		// Still unlisted (nothing links to it), but easier to send than the
		// token, and guessable in a way the token is not.
		short := func(w http.ResponseWriter, r *http.Request) {
			http.Redirect(w, r, "/dist/"+d.downloadToken+"/", http.StatusFound)
		}
		mux.HandleFunc("GET /"+d.alias, short)
		mux.HandleFunc("GET /"+d.alias+"/{$}", short)
	}
}

var aliasPattern = regexp.MustCompile(`^[a-z0-9-]{1,32}$`)

func same(a, b string) bool { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }

func (d *dist) meta() (distMeta, bool) { return d.metaOf(apkMetaFile) }

func (d *dist) metaOf(name string) (distMeta, bool) {
	var m distMeta
	b, err := os.ReadFile(filepath.Join(d.dir, name))
	if err != nil || json.Unmarshal(b, &m) != nil {
		return m, false
	}
	return m, true
}

func (d *dist) upload(w http.ResponseWriter, r *http.Request, file, metaFile string) {
	if !same(r.Header.Get("Authorization"), "Bearer "+d.uploadToken) {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	version := r.Header.Get("X-Version")
	if !versionPattern.MatchString(version) {
		http.Error(w, "X-Version required", http.StatusBadRequest)
		return
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if err := os.MkdirAll(d.dir, 0o755); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	// Written beside the old one, then moved over it: a download never sees half a file.
	tmp, err := os.CreateTemp(d.dir, "upload-*")
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer os.Remove(tmp.Name())
	hash := sha256.New()
	n, err := io.Copy(io.MultiWriter(tmp, hash), http.MaxBytesReader(w, r.Body, maxAPKBytes))
	tmp.Close()
	if err != nil || n == 0 {
		http.Error(w, "upload failed", http.StatusBadRequest)
		return
	}
	if err := os.Rename(tmp.Name(), filepath.Join(d.dir, file)); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	m := distMeta{Version: version, Size: n, SHA256: hex.EncodeToString(hash.Sum(nil)), Uploaded: time.Now().UTC()}
	b, _ := json.Marshal(m)
	if err := os.WriteFile(filepath.Join(d.dir, metaFile), b, 0o644); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(b)
}

// base is where the dist files are, as the request reached them.
func (d *dist) base(r *http.Request) string {
	scheme := "http"
	if r.TLS != nil || r.Header.Get("X-Forwarded-Proto") == "https" {
		scheme = "https"
	}
	return scheme + "://" + r.Host + "/dist/" + d.downloadToken
}

// obtainiumApp is the build as Obtainium takes it: the same JSON in the
// import file and in the obtainium://app/ link. Its source is the download
// page, where it finds the APK's link and reads the version from its name.
func (d *dist) obtainiumApp(r *http.Request) map[string]any {
	return map[string]any{
		"id":                d.androidID,
		"url":               d.base(r) + "/",
		"author":            "Melee Tactics",
		"name":              "Melee Tactics",
		"preferredApkIndex": 0,
		"additionalSettings": `{"trackOnly":false,"versionExtractionRegEx":"MeleeTactics-([0-9][0-9A-Za-z.+-]*)\\.apk",` +
			`"matchGroupToUse":"$1","apkFilterRegEx":"MeleeTactics-.*\\.apk","autoApkFilterByArch":false,` +
			`"appName":"Melee Tactics","shizukuPretendToBeGooglePlay":false}`,
	}
}

var pageTemplate = template.Must(template.New("page").Parse(`<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Melee Tactics for Android</title>
<style>
  body { margin: 0; background: #0b0b10; color: #e8e8f0; font: 16px/1.5 system-ui, sans-serif; }
  main { max-width: 440px; margin: 0 auto; padding: 32px 20px; text-align: center; }
  img { width: 96px; height: 96px; border-radius: 22px; }
  h1 { font-size: 26px; letter-spacing: 0.05em; margin: 16px 0 4px; }
  .version { color: #9a9ab0; font-size: 14px; }
  a.button { display: block; margin: 18px 0; padding: 14px; border-radius: 12px; font-weight: 700;
             text-decoration: none; }
  a.gold { background: linear-gradient(#ffd866, #e0a820); color: #1a1406; box-shadow: 0 3px 0 #8a6410; }
  a.dark { background: #2c2c3a; color: #e8e8f0; box-shadow: 0 3px 0 #1a1a22; }
  p { color: #9a9ab0; font-size: 14px; }
</style>
<main>
  <img src="icon.png" alt="">
  <h1>MELEE TACTICS</h1>
  {{if .Version}}<div class="version">Android {{.Version}}, {{.Size}}</div>
  <a class="button gold" href="{{.Obtainium}}">Add to Obtainium</a>
  <a class="button dark" href="{{.APK}}">Download {{.File}}</a>
  <p>Obtainium installs Melee Tactics and keeps it up to date. Without it, download the APK and open it to install.
     You'll need your own Super Smash Bros. Melee disc image (NTSC 1.02); none is included.</p>
  {{else}}<p>No Android build has been uploaded yet.</p>{{end}}
</main>
</html>
`))

func size(n int64) string { return fmt.Sprintf("%.1f MB", float64(n)/(1<<20)) }

func (d *dist) page(w http.ResponseWriter, r *http.Request) {
	if !same(r.PathValue("token"), d.downloadToken) {
		http.NotFound(w, r)
		return
	}
	data := map[string]any{}
	if m, ok := d.meta(); ok {
		app, _ := json.Marshal(d.obtainiumApp(r))
		file := "MeleeTactics-" + m.Version + ".apk"
		data = map[string]any{
			"Version":   m.Version,
			"Size":      size(m.Size),
			"File":      file,
			"APK":       file,
			"Obtainium": template.URL("obtainium://app/" + url.PathEscape(string(app))),
		}
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	pageTemplate.Execute(w, data)
}

func (d *dist) file(w http.ResponseWriter, r *http.Request) {
	if !same(r.PathValue("token"), d.downloadToken) {
		http.NotFound(w, r)
		return
	}
	name := r.PathValue("file")
	switch {
	case name == "icon.png":
		w.Header().Set("Content-Type", "image/png")
		w.Write(distIcon)
	case name == "obtainium.json":
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Content-Disposition", `attachment; filename="melee-tactics-obtainium.json"`)
		json.NewEncoder(w).Encode(map[string]any{"apps": []any{d.obtainiumApp(r)}})
	case name == "latest.json":
		m, ok := d.meta()
		if !ok {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-cache")
		json.NewEncoder(w).Encode(map[string]any{"apk": map[string]any{
			"version": m.Version, "date": m.Uploaded, "size": m.Size, "sha256": m.SHA256,
			"url": d.base(r) + "/MeleeTactics-" + m.Version + ".apk",
		}})
	case strings.HasPrefix(name, "MeleeTactics") && strings.HasSuffix(name, ".apk"):
		f, err := os.Open(filepath.Join(d.dir, apkFile))
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer f.Close()
		st, err := f.Stat()
		if err != nil {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/vnd.android.package-archive")
		w.Header().Set("Content-Disposition", `attachment; filename="`+name+`"`)
		if m, ok := d.meta(); ok {
			w.Header().Set("ETag", `"`+m.SHA256[:32]+`"`)
		}
		http.ServeContent(w, r, name, st.ModTime(), f)
	default:
		http.NotFound(w, r)
	}
}

var iosPageTemplate = template.Must(template.New("ios").Parse(`<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Melee Tactics for iPhone</title>
<style>
  body { margin: 0; background: #0b0b10; color: #e8e8f0; font: 16px/1.5 system-ui, sans-serif; }
  main { max-width: 440px; margin: 0 auto; padding: 32px 20px; text-align: center; }
  img { width: 96px; height: 96px; border-radius: 22px; }
  h1 { font-size: 26px; letter-spacing: 0.05em; margin: 16px 0 4px; }
  .version { color: #9a9ab0; font-size: 14px; }
  a.button { display: block; margin: 18px 0; padding: 14px; border-radius: 12px; font-weight: 700;
             text-decoration: none; background: linear-gradient(#ffd866, #e0a820); color: #1a1406;
             box-shadow: 0 3px 0 #8a6410; }
  p { color: #9a9ab0; font-size: 14px; }
</style>
<main>
  <img src="../icon.png" alt="">
  <h1>MELEE TACTICS</h1>
  {{if .Version}}<div class="version">iOS {{.Version}}, {{.Size}}</div>
  <a class="button" href="{{.Install}}">Install</a>
  <p>Open this page in Safari on an iPhone registered for testing. After installing, the app is on the Home Screen.
     You'll need your own Super Smash Bros. Melee disc image (NTSC 1.02); none is included.</p>
  {{else}}<p>No iOS build has been uploaded yet.</p>{{end}}
</main>
</html>
`))

func (d *dist) iosPage(w http.ResponseWriter, r *http.Request) {
	if !same(r.PathValue("token"), d.downloadToken) {
		http.NotFound(w, r)
		return
	}
	data := map[string]any{}
	if m, ok := d.metaOf(ipaMetaFile); ok {
		manifest := d.base(r) + "/ios/manifest.plist"
		data = map[string]any{
			"Version": m.Version,
			"Size":    size(m.Size),
			"Install": template.URL("itms-services://?action=download-manifest&url=" + url.QueryEscape(manifest)),
		}
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	iosPageTemplate.Execute(w, data)
}

func (d *dist) iosFile(w http.ResponseWriter, r *http.Request) {
	if !same(r.PathValue("token"), d.downloadToken) {
		http.NotFound(w, r)
		return
	}
	m, ok := d.metaOf(ipaMetaFile)
	if !ok {
		http.NotFound(w, r)
		return
	}
	switch r.PathValue("file") {
	case "manifest.plist":
		var b strings.Builder
		esc := func(s string) string {
			var e strings.Builder
			template.HTMLEscape(&e, []byte(s))
			return e.String()
		}
		fmt.Fprintf(&b, `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array><dict>
    <key>assets</key>
    <array><dict>
      <key>kind</key><string>software-package</string>
      <key>url</key><string>%s</string>
    </dict></array>
    <key>metadata</key>
    <dict>
      <key>bundle-identifier</key><string>%s</string>
      <key>bundle-version</key><string>%s</string>
      <key>kind</key><string>software</string>
      <key>title</key><string>Melee Tactics</string>
    </dict>
  </dict></array>
</dict>
</plist>
`, esc(d.base(r)+"/ios/"+ipaFile), esc(d.iosID), esc(m.Version))
		w.Header().Set("Content-Type", "application/xml")
		w.Header().Set("Cache-Control", "no-cache")
		io.WriteString(w, b.String())
	case ipaFile:
		f, err := os.Open(filepath.Join(d.dir, ipaFile))
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer f.Close()
		st, err := f.Stat()
		if err != nil {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("ETag", `"`+m.SHA256[:32]+`"`)
		http.ServeContent(w, r, ipaFile, st.ModTime(), f)
	default:
		http.NotFound(w, r)
	}
}
