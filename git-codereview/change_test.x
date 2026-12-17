// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import strings
import testing

export function test_change(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    t.logf("main -> main")
    test_main(t, "change", "main")
    test_ran(t, "git checkout -q main")
    let mutable branchpoint = strings::trim_space(trun(t, gt.client, "git", "rev-parse", "HEAD"))
    test_commit_msg = "foo: my commit msg"
    t.logf("main -> work")
    test_main(t, "change", "work")
    test_ran(t, "git checkout -q -b work HEAD", "git branch -q --set-upstream-to origin/main")
    t.logf("work -> main")
    test_main(t, "change", "main")
    test_ran(t, "git checkout -q main")
    t.logf("main -> work with staged changes")
    write(t, gt.client + "/file", "new content", 0644)
    trun(t, gt.client, "git", "add", "file")
    test_main(t, "change", "work")
    test_ran(t, "git checkout -q work", "git commit -q --allow-empty -m foo: my commit msg")
    t.logf("work -> work2")
    test_main(t, "change", "work2")
    test_ran(t, "git checkout -q -b work2 " + branchpoint, "git branch -q --set-upstream-to origin/main")
    t.logf("work2 -> dev.branch")
    test_main(t, "change", "dev.branch")
    test_ran(t, "git checkout -q -t -b dev.branch origin/dev.branch")
    test_main(t, "pending", "-c")
    test_printed_stdout(t, "tracking dev.branch")
    test_main(t, "change", "main")
    test_main(t, "change", "work2")
    t.logf("server work × 2")
    gt.server_work(t)
    gt.server_work(t)
    test_main(t, "sync")
    t.logf("-> work with server ahead")
    test_main(t, "change", "work")
    test_printed_stderr(t, "warning: 2 commits behind origin/main; run 'git codereview sync' to update")
}

export function test_change_head(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_main_died(t, "change", "HeAd")
    test_printed_stderr(t, "invalid branch name \"HeAd\": ref name HEAD is reserved for git")
}

export function test_message_re(mutable t: &testing::T) {
    for c in ([struct { in: string, want: boolean }]) { struct { in: string, want: boolean } { in: "blah", want: false }, struct { in: string, want: boolean } { in: "[release-branch.go1.4] blah", want: false }, struct { in: string, want: boolean } { in: "[release-branch.go1.4] math: fix cosine", want: true }, struct { in: string, want: boolean } { in: "math: fix cosine", want: true }, struct { in: string, want: boolean } { in: "math/rand: make randomer", want: true }, struct { in: string, want: boolean } { in: "math/rand, crypto/rand: fix random sources", want: true }, struct { in: string, want: boolean } { in: "cmd/internal/rsc.io/x86: update from external repo", want: true }, struct { in: string, want: boolean } { in: "_content/blog: fix typos", want: true } } {
        let mutable got = message_re.match_string(c.in)
        if got != c.want {
            t.errorf("MatchString(%q) = %v, want %v", c.in, got, c.want)
        }
    }
}

export function test_change_amend_commit(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_commit_msg = "foo: amended commit message"
    gt.work(t)
    write(t, gt.client + "/file", "new content in work to be amend", 0644)
    trun(t, gt.client, "git", "add", "file")
    test_main(t, "change")
}

export function test_change_fail_amend_with_multiple_pending(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_commit_msg = "foo: amended commit message"
    gt.work(t)
    gt.work(t)
    write(t, gt.client + "/file", "new content in work to be amend", 0644)
    trun(t, gt.client, "git", "add", "file")
    test_main_died(t, "change")
    test_printed_stderr(t, "multiple changes pending")
}

export function test_change_cl(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    write(t, gt.server + "/codereview.cfg", "gerrit: on", 0644)
    trun(t, gt.server, "git", "add", "codereview.cfg")
    trun(t, gt.server, "git", "commit", "-m", "codereview.cfg on main")
    trun(t, gt.client, "git", "pull")
    defer srv.done()
    let mutable hash1 = trim(trun(t, gt.server, "git", "rev-parse", "dev.branch"))
    let mutable hash2 = trim(trun(t, gt.server, "git", "rev-parse", "release.branch"))
    trun(t, gt.server, "git", "update-ref", "refs/changes/00/100/1", hash1)
    trun(t, gt.server, "git", "update-ref", "refs/changes/00/100/2", hash2)
    trun(t, gt.server, "git", "update-ref", "refs/changes/00/100/3", hash1)
    srv.set_reply("/a/changes/100", GerritReply { f: function() -> GerritReply {
        let mutable change_json = "{\n\t\t\t\"current_revision\": \"HASH\",\n\t\t\t\"revisions\": {\n\t\t\t\t\"HASH\": {\n\t\t\t\t\t\"_number\": 3\n\t\t\t\t}\n\t\t\t}\n\t\t}"
        change_json = strings::replace(change_json, "HASH", hash1, -1)
        return GerritReply { body: ")]}'\n" + change_json }
    } })
    let mutable check_change_cl = function(mutable arg: string, mutable ref: string, mutable hash: string) {
        test_main(t, "change", "main")
        test_main(t, "change", arg)
        test_ran(t, fmt::sprintf("git fetch -q origin %s", ref), "git checkout -q FETCH_HEAD")
        if hash != trim(trun(t, gt.client, "git", "rev-parse", "HEAD")) {
            t.fatalf("hash do not match for CL %s", arg)
        }
    }
    check_change_cl("100/1", "refs/changes/00/100/1", hash1)
    check_change_cl("100/2", "refs/changes/00/100/2", hash2)
    check_change_cl("100", "refs/changes/00/100/3", hash1)
    write(t, gt.server + "/codereview.cfg", "nothing: here", 0644)
    trun(t, gt.server, "git", "add", "codereview.cfg")
    trun(t, gt.server, "git", "commit", "-m", "new codereview.cfg on main")
    test_main(t, "change", "main")
    trun(t, gt.client, "git", "pull", "-r")
    trun(t, gt.client, "git", "remote", "set-url", "origin", "https://github.com/google/not-a-project")
    test_main(t, "change", "-n", "123")
    test_no_stdout(t)
    test_printed_stderr(t, "git fetch -q origin pull/123/head", "git checkout -q FETCH_HEAD")
}

export function test_change_with_message(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_main(t, "change", "new_branch")
    test_main(t, "change", "-m", "foo: some commit message")
    test_ran(t, "git commit -q --allow-empty -m foo: some commit message")
}

export function test_change_with_signoff(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_main(t, "change", "new_branch")
    test_main(t, "change", "-s", "-m", "foo: bar")
    test_ran(t, "git commit -q --allow-empty -m foo: bar -s")
}
