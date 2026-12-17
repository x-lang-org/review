// Copyright 2015 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import reflect
import testing

export function test_parse_config(mutable t: &testing::T) {
    let mutable cases = ([struct { raw: string, want: {string: string}, wanterr: boolean }]) { struct { raw: string, want: {string: string}, wanterr: boolean } { raw: "", want: ({string: string})::new() }, struct { raw: string, want: {string: string}, wanterr: boolean } { raw: "issuerepo: golang/go", want: ({string: string}) { "issuerepo": "golang/go" } }, struct { raw: string, want: {string: string}, wanterr: boolean } { raw: "# comment", want: ({string: string})::new() }, struct { raw: string, want: {string: string}, wanterr: boolean } { raw: "# comment\n  k  :   v   \n# comment 2\n\n k2:v2\n", want: ({string: string}) { "k": "v", "k2": "v2" } } }
    for tt in cases {
        let (mutable cfg, mutable err) = parse_config(tt.raw)
        if (err != nil) != tt.wanterr {
            t.errorf("parse(%q) error: %v", tt.raw, err)
            continue
        }
        if not reflect::deep_equal(cfg, tt.want) {
            t.errorf("parse(%q)=%v want %v", tt.raw, cfg, tt.want)
        }
    }
}

export function test_have_gerrit_internal(mutable t: &testing::T) {
    let mutable tests = ([struct { gerrit: string, origin: string, want: boolean }]) { struct { gerrit: string, origin: string, want: boolean } { gerrit: "off", want: false }, struct { gerrit: string, origin: string, want: boolean } { gerrit: "on", want: true }, struct { gerrit: string, origin: string, want: boolean } { origin: "invalid url", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "https://github.com/golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "http://github.com/golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git@github.com:golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git@github.com:golang/go.git", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git@github.com:/golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git@github.com:/golang/go.git", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "ssh://git@github.com/golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "ssh://git@github.com/golang/go.git", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git+ssh://git@github.com/golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git+ssh://git@github.com/golang/go.git", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git://github.com/golang/go", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "git://github.com/golang/go.git", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "sso://go/tools", want: true }, struct { gerrit: string, origin: string, want: boolean } { origin: "rpc://go/tools", want: true }, struct { gerrit: string, origin: string, want: boolean } { origin: "http://go.googlesource.com/sys", want: false }, struct { gerrit: string, origin: string, want: boolean } { origin: "https://go.googlesource.com/review", want: true }, struct { gerrit: string, origin: string, want: boolean } { origin: "https://go.googlesource.com/review/", want: true } }
    for test in tests {
        {
            let mutable got = have_gerrit_internal(test.gerrit, test.origin)
            if got != test.want {
                t.errorf("haveGerritInternal(%q, %q) = %t, want %t", test.gerrit, test.origin, got, test.want)
            }
        }
    }
}
