// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import os
import path.filepath
import testing

let auth_tests = ([struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean }]) { struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { cookiefile: " ", died: true }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { netrc: "machine go.googlesource.com login u1 password pw\n", cookiefile: " ", user: "u1", password: "pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { cookiefile: "go.googlesource.com	TRUE	/	TRUE	2147483647	o2	git-u2=pw\n", cookie_name: "o2", cookie_value: "git-u2=pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { cookiefile: ".googlesource.com	TRUE	/	TRUE	2147483647	o3	git-u3=pw\n", cookie_name: "o3", cookie_value: "git-u3=pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { cookiefile: ".googlesource.com	TRUE	/	TRUE	2147483647	o4	WRONG\n" + "go.googlesource.com	TRUE	/	TRUE	2147483647	o4	git-u4=pw\n", cookie_name: "o4", cookie_value: "git-u4=pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { cookiefile: "go.googlesource.com	TRUE	/	TRUE	2147483647	o5	git-u5=pw\n" + ".googlesource.com	TRUE	/	TRUE	2147483647	o5	WRONG\n", cookie_name: "o5", cookie_value: "git-u5=pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { netrc: "machine go.googlesource.com login u6 password pw\n", cookiefile: "BOGUS", user: "u6", password: "pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { netrc: "BOGUS", cookiefile: "go.googlesource.com	TRUE	/	TRUE	2147483647	o7	git-u7=pw\n", cookie_name: "o7", cookie_value: "git-u7=pw" }, struct { netrc: string, cookiefile: string, user: string, password: string, cookie_name: string, cookie_value: string, died: boolean } { netrc: "machine go.googlesource.com login u8 password pw\n", cookiefile: "MISSING", user: "u8", password: "pw" } }

export function test_load_auth(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    defer os::setenv("HOME", os::getenv("HOME"))
    os::setenv("HOME", gt.client)
    test_home_dir = gt.client
    let mutable netrc = filepath::join(gt.client, netrc_name())
    defer function() {
        test_home_dir = ""
    }()
    trun(t, gt.client, "git", "config", "remote.origin.url", "https://go.googlesource.com/go")
    for (i, tt) in auth_tests {
        t.logf("#%d", i)
        auth.initialized = false
        auth.user = ""
        auth.password = ""
        auth.cookie_name = ""
        auth.cookie_value = ""
        trun(t, gt.client, "git", "config", "http.cookiefile", "XXX")
        trun(t, gt.client, "git", "config", "--unset", "http.cookiefile")
        remove(t, netrc)
        remove(t, gt.client + "/.cookies")
        if tt.netrc != "" {
            write(t, netrc, tt.netrc, 0644)
        }
        if tt.cookiefile != "" {
            if tt.cookiefile != "MISSING" {
                write(t, gt.client + "/.cookies", tt.cookiefile, 0644)
            }
            trun(t, gt.client, "git", "config", "http.cookiefile", "~/.cookies")
        }
        if tt.died {
            test_main_died(t, "test-loadAuth")
        } else {
            test_main(t, "test-loadAuth")
        }
        if (auth.user != tt.user) or (auth.password != tt.password) {
            t.errorf("#%d: have user, password = %q, %q, want %q, %q", i, auth.user, auth.password, tt.user, tt.password)
        }
        if (auth.cookie_name != tt.cookie_name) or (auth.cookie_value != tt.cookie_value) {
            t.errorf("#%d: have cookie name, value = %q, %q, want %q, %q", i, auth.cookie_name, auth.cookie_value, tt.cookie_name, tt.cookie_value)
        }
    }
}

export function test_load_gerrit_origin(mutable t: &testing::T) {
    let mutable list = ([struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string }]) { struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string } { origin: "", origin_url: "https://go.googlesource.com/crypto", host: "go.googlesource.com", url: "https://go-review.googlesource.com", project: "crypto" }, struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string } { origin: "", origin_url: "sso://go/tools", host: "go.googlesource.com", url: "https://go-review.googlesource.com", project: "tools" }, struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string } { origin: "", origin_url: "rpc://go/tools", host: "go.googlesource.com", url: "https://go-review.googlesource.com", project: "tools" }, struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string } { origin: "https://gerrit.mysite.com", origin_url: "https://gerrit.mysite.com/projectA", host: "gerrit.mysite.com", url: "https://gerrit.mysite.com", project: "projectA" }, struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string } { origin: "https://mysite.com/gerrit", origin_url: "https://mysite.com/gerrit/projectA", host: "mysite.com", url: "https://mysite.com/gerrit", project: "projectA" }, struct { origin: string, origin_url: string, fail: boolean, host: string, url: string, project: string } { origin: "https://mysite.com/gerrit", origin_url: "https://mysite.com/gerrit/sub/projectA", host: "mysite.com", url: "https://mysite.com/gerrit", project: "sub/projectA" } }
    for item in list {
        auth.initialized = false
        auth.host = ""
        auth.url = ""
        auth.project = ""
        let mutable err = load_gerrit_origin_internal(item.origin, item.origin_url)
        if (err != nil) and not item.fail {
            t.errorf("unexpected error from item %q %q: %v", item.origin, item.origin_url, err)
            continue
        }
        if ((auth.host != item.host) or (auth.url != item.url)) or (auth.project != item.project) {
            t.errorf("want %q %q %q, got %q %q %q", item.host, item.url, item.project, auth.host, auth.url, auth.project)
            continue
        }
        if item.fail {
            continue
        }
        let mutable have = have_gerrit_internal(item.origin, item.origin_url)
        if not have {
            t.errorf("for %q %q expect haveGerrit() == true, but got false", item.origin, item.origin_url)
        }
    }
}
