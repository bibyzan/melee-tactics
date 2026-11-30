// SPDX-License-Identifier: GPL-3.0-or-later
package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDist(t *testing.T) {
	saved := downloads
	defer func() { downloads = saved }()
	downloads = &dist{dir: t.TempDir(), uploadToken: "up", downloadToken: "down", androidID: "com.example.app", alias: "android"}
	srv := httptest.NewServer(httpMux(&hub{rooms: map[string]*room{}}))
	defer srv.Close()

	put := func(token, version, body string) int {
		req, _ := http.NewRequest(http.MethodPut, srv.URL+"/dist/apk", strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("X-Version", version)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		return res.StatusCode
	}
	get := func(path string) (int, string) {
		res, err := http.Get(srv.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		return res.StatusCode, string(b)
	}

	if code := put("wrong", "0.1.0.1", "apk"); code != http.StatusUnauthorized {
		t.Fatalf("upload with a wrong token: %d", code)
	}
	if code, _ := get("/dist/down/"); code != http.StatusOK {
		t.Fatalf("page before any upload: %d", code)
	}
	if code := put("up", "0.1.0.2", "the apk"); code != http.StatusOK {
		t.Fatalf("upload: %d", code)
	}
	if code, _ := get("/dist/wrong/"); code != http.StatusNotFound {
		t.Fatalf("page with a wrong token: %d", code)
	}
	_, page := get("/dist/down/")
	if !strings.Contains(page, "MeleeTactics-0.1.0.2.apk") || !strings.Contains(page, "obtainium://app/") {
		t.Fatalf("page lacks the APK or the Obtainium link:\n%s", page)
	}
	if _, body := get("/dist/down/MeleeTactics-0.1.0.2.apk"); body != "the apk" {
		t.Fatalf("apk: %q", body)
	}
	_, latest := get("/dist/down/latest.json")
	var l struct{ APK struct{ Version string } }
	if json.Unmarshal([]byte(latest), &l) != nil || l.APK.Version != "0.1.0.2" {
		t.Fatalf("latest.json: %s", latest)
	}
	_, import_ := get("/dist/down/obtainium.json")
	if !strings.Contains(import_, `"id":"com.example.app"`) {
		t.Fatalf("obtainium.json: %s", import_)
	}
	if code, _ := get("/dist/down/icon.png"); code != http.StatusOK {
		t.Fatalf("icon: %d", code)
	}
	// The short link leads to the page.
	if code, body := get("/android"); code != http.StatusOK || !strings.Contains(body, "Add to Obtainium") {
		t.Fatalf("short link: %d", code)
	}
}

func TestDistIOS(t *testing.T) {
	saved := downloads
	defer func() { downloads = saved }()
	downloads = &dist{dir: t.TempDir(), uploadToken: "up", downloadToken: "down", iosID: "com.example.app"}
	srv := httptest.NewServer(httpMux(&hub{rooms: map[string]*room{}}))
	defer srv.Close()
	get := func(path string) (int, string) {
		res, err := http.Get(srv.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		return res.StatusCode, string(b)
	}

	if _, page := get("/ios"); !strings.Contains(page, "No iOS build") {
		t.Fatalf("page before an upload:\n%s", page)
	}
	req, _ := http.NewRequest(http.MethodPut, srv.URL+"/dist/ipa", strings.NewReader("the ipa"))
	req.Header.Set("Authorization", "Bearer up")
	req.Header.Set("X-Version", "0.1.0")
	res, err := http.DefaultClient.Do(req)
	if err != nil || res.StatusCode != http.StatusOK {
		t.Fatalf("upload: %v %v", err, res)
	}
	res.Body.Close()
	if _, page := get("/ios"); !strings.Contains(page, "itms-services://?action=download-manifest&amp;url=") {
		t.Fatalf("page lacks the install link:\n%s", page)
	}
	_, manifest := get("/dist/down/ios/manifest.plist")
	if !strings.Contains(manifest, "<string>com.example.app</string>") ||
		!strings.Contains(manifest, "/dist/down/ios/MeleeTactics.ipa</string>") {
		t.Fatalf("manifest:\n%s", manifest)
	}
	if _, body := get("/dist/down/ios/MeleeTactics.ipa"); body != "the ipa" {
		t.Fatalf("ipa: %q", body)
	}
	if code, _ := get("/dist/wrong/ios/MeleeTactics.ipa"); code != http.StatusNotFound {
		t.Fatalf("ipa with a wrong token: %d", code)
	}
	// The Android build is untouched.
	if _, page := get("/dist/down/"); strings.Contains(page, "Download MeleeTactics") {
		t.Fatalf("an ipa upload showed as an APK")
	}
}

func TestDistOff(t *testing.T) {
	saved := downloads
	defer func() { downloads = saved }()
	downloads = &dist{dir: t.TempDir()}
	srv := httptest.NewServer(httpMux(&hub{rooms: map[string]*room{}}))
	defer srv.Close()
	req, _ := http.NewRequest(http.MethodPut, srv.URL+"/dist/apk", strings.NewReader("x"))
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode == http.StatusOK {
		t.Fatal("upload accepted with no tokens set")
	}
}
