// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import os
import os.exec
import regexp
import strings
import testing

export function test_pending_none(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_pending(t, "\n\t\tmain (current branch)\n\n\t")
}

export function test_pending_none_branch(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    trun(t, gt.client, "git", "checkout", "--no-track", "-b", "work")
    test_pending(t, "\n\t\twork (current branch)\n\n\t")
}

export function test_pending_basic(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    test_pending(t, "\n\t\twork REVHASH..REVHASH (current branch)\n\t\t+ REVHASH\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
}

export function test_pending_complex(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    write(t, gt.server + "/file", "v2", 0644)
    trun(t, gt.server, "git", "commit", "-a", "-m", "v2")
    write(t, gt.server + "/file", "v3", 0644)
    trun(t, gt.server, "git", "commit", "-a", "-m", "v3")
    trun(t, gt.client, "git", "fetch")
    trun(t, gt.client, "git", "checkout", "-b", "work3ignored", "-t", "origin/main")
    write(t, gt.server + "/file", "v4", 0644)
    trun(t, gt.server, "git", "commit", "-a", "-m", "v4")
    trun(t, gt.client, "git", "fetch")
    trun(t, gt.client, "git", "checkout", "-b", "work2", "-t", "origin/main")
    write(t, gt.client + "/file", "modify", 0644)
    write(t, gt.client + "/file1", "new", 0644)
    trun(t, gt.client, "git", "add", "file", "file1")
    trun(t, gt.client, "git", "commit", "-m", "some changes")
    write(t, gt.client + "/file1", "modify", 0644)
    write(t, gt.client + "/afile1", "new", 0644)
    trun(t, gt.client, "git", "add", "file1", "afile1")
    write(t, gt.client + "/file1", "modify again", 0644)
    write(t, gt.client + "/file", "modify again", 0644)
    write(t, gt.client + "/bfile", "untracked", 0644)
    test_pending(t, "\n\t\twork2 REVHASH..REVHASH (current branch)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tbfile\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\t\tfile1\n\t\t\tFiles staged:\n\t\t\t\tafile1\n\t\t\t\tfile1\n\n\t\t+ REVHASH\n\t\t\tsome changes\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\t\t\t\tfile1\n\n\t\twork REVHASH..REVHASH (3 behind)\n\t\t+ REVHASH\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_args(t, ([string]) { "-c" }, "\n\t\twork2 REVHASH..REVHASH (current branch)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tbfile\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\t\tfile1\n\t\t\tFiles staged:\n\t\t\t\tafile1\n\t\t\t\tfile1\n\n\t\t+ REVHASH\n\t\t\tsome changes\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\t\t\t\tfile1\n\n\t")
    test_pending_args(t, ([string]) { "-c", "-s" }, "\n\t\twork2 REVHASH..REVHASH (current branch)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tbfile\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\t\tfile1\n\t\t\tFiles staged:\n\t\t\t\tafile1\n\t\t\t\tfile1\n\t\t+ REVHASH some changes\n\n\t")
    test_pending_args(t, ([string]) { "-g" }, "\n\t\t- branch work updated 0001-01-01 00:00:00 +0000 UTC\n\t\t- branch work2 updated 0001-01-01 00:00:00 +0000 UTC\n\t")
}

export function test_pending_multi_change(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    write(t, gt.client + "/file", "v2", 0644)
    trun(t, gt.client, "git", "commit", "-a", "-m", "v2")
    write(t, gt.client + "/file", "v4", 0644)
    trun(t, gt.client, "git", "add", "file")
    write(t, gt.client + "/file", "v5", 0644)
    write(t, gt.client + "/file2", "v6", 0644)
    test_pending(t, "\n\t\twork REVHASH..REVHASH (current branch)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tfile2\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\tFiles staged:\n\t\t\t\tfile\n\n\t\t+ REVHASH\n\t\t\tv2\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t\t+ REVHASH\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_args(t, ([string]) { "-s" }, "\n\t\twork REVHASH..REVHASH (current branch)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tfile2\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\tFiles staged:\n\t\t\t\tfile\n\t\t+ REVHASH v2\n\t\t+ REVHASH msg\n\n\t")
    test_pending_args(t, ([string]) { "-g" }, "\n\t\t- branch work updated 0001-01-01 00:00:00 +0000 UTC\n\t")
}

export function test_pending_gerrit(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    test_pending(t, "\n\t\twork REVHASH..REVHASH (current branch)\n\t\t+ REVHASH\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_reply(srv, "I123456789", current_branch().pending()[0].hash, "MERGED", 0)
    write(t, gt.server + "/file", "v4", 0644)
    trun(t, gt.server, "git", "add", "file")
    trun(t, gt.server, "git", "commit", "-m", "msg")
    test_pending_args(t, ([string]) { "-l" }, "\n\t\twork REVHASH..REVHASH (current branch)\n\t\t+ REVHASH\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_args(t, ([string]) { "-l", "-s" }, "\n\t\twork REVHASH..REVHASH (current branch)\n\t\t+ REVHASH msg\n\n\t")
    test_pending(t, "\n\t\twork REVHASH..REVHASH (current branch, all mailed, all submitted, 1 behind)\n\t\t+ REVHASH http://127.0.0.1:PORT/1234 (mailed, submitted)\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tCode-Review:\n\t\t\t\t+1 Grace Emlin\n\t\t\t\t-2 George Opher\n\t\t\tOther-Label:\n\t\t\t\t+2 The Owner\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_args(t, ([string]) { "-s" }, "\n\t\twork REVHASH..REVHASH (current branch, all mailed, all submitted, 1 behind)\n\t\t+ REVHASH msg (CL 1234 -2 +1, mailed, submitted)\n\n\t")
    test_pending_args(t, ([string]) { "-l" }, "\n\t\twork REVHASH..REVHASH (current branch, 1 behind)\n\t\t+ REVHASH\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_args(t, ([string]) { "-l", "-s" }, "\n\t\twork REVHASH..REVHASH (current branch, 1 behind)\n\t\t+ REVHASH msg\n\n\t")
    test_pending_args(t, ([string]) { "-g" }, "\n\t\t- branch work submitted\n\t")
}

export function test_pending_gerrit_multi_change(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable hash1 = current_branch().pending()[0].hash
    write(t, gt.client + "/file", "v2", 0644)
    trun(t, gt.client, "git", "commit", "-a", "-m", "v2\n\nChange-Id: I2345")
    let mutable hash2 = current_branch().pending()[0].hash
    write(t, gt.client + "/file", "v4", 0644)
    trun(t, gt.client, "git", "add", "file")
    write(t, gt.client + "/file", "v5", 0644)
    write(t, gt.client + "/file2", "v6", 0644)
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    test_pending_reply(srv, "I123456789", hash1, "MERGED", 0)
    test_pending_reply(srv, "I2345", hash2, "NEW", 99)
    test_pending(t, "\n\t\twork REVHASH..REVHASH (current branch, all mailed)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tfile2\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\tFiles staged:\n\t\t\t\tfile\n\n\t\t+ REVHASH http://127.0.0.1:PORT/1234 (mailed, 99 unresolved comments)\n\t\t\tv2\n\n\t\t\tChange-Id: I2345\n\n\t\t\tCode-Review:\n\t\t\t\t+1 Grace Emlin\n\t\t\t\t-2 George Opher\n\t\t\tOther-Label:\n\t\t\t\t+2 The Owner\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t\t+ REVHASH http://127.0.0.1:PORT/1234 (mailed, submitted)\n\t\t\tmsg\n\n\t\t\tChange-Id: I123456789\n\n\t\t\tCode-Review:\n\t\t\t\t+1 Grace Emlin\n\t\t\t\t-2 George Opher\n\t\t\tOther-Label:\n\t\t\t\t+2 The Owner\n\t\t\tFiles in this change:\n\t\t\t\tfile\n\n\t")
    test_pending_args(t, ([string]) { "-s" }, "\n\t\twork REVHASH..REVHASH (current branch, all mailed)\n\t\t+ uncommitted changes\n\t\t\tFiles untracked:\n\t\t\t\tfile2\n\t\t\tFiles unstaged:\n\t\t\t\tfile\n\t\t\tFiles staged:\n\t\t\t\tfile\n\t\t+ REVHASH v2 (CL 1234 -2 +1, mailed, 99 unresolved comments)\n\t\t+ REVHASH msg (CL 1234 -2 +1, mailed, submitted)\n\n\t")
    test_pending_args(t, ([string]) { "-g" }, "\n\t\t- branch work updated 2025-02-06 00:00:00 +0000 UTC\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t")
}

export function test_pending_gerrit_multi_change15(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    gt.work(t)
    let mutable hash1 = current_branch().pending()[0].hash
    test_pending_reply(srv, "I123456789", hash1, "MERGED", 0)
    {
        let mutable i = 1
        while i < 15 {
            write(t, gt.client + "/file", fmt::sprintf("v%d", i), 0644)
            trun(t, gt.client, "git", "commit", "-a", "-m", fmt::sprintf("v%d\n\nChange-Id: I%010d", i, i))
            let mutable hash2 = current_branch().pending()[0].hash
            test_pending_reply(srv, fmt::sprintf("I%010d", i), hash2, "NEW", 0)
            i += 1
        }
    }
    test_pending_args(t, ([string]) { "-s" }, "\n\t\twork REVHASH..REVHASH (current branch, all mailed)\n\t\t+ REVHASH v14 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v13 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v12 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v11 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v10 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v9 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v8 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v7 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v6 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v5 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v4 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v3 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v2 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH v1 (CL 1234 -2 +1, mailed)\n\t\t+ REVHASH msg (CL 1234 -2 +1, mailed, submitted)\n\n\t")
    test_pending_args(t, ([string]) { "-g" }, "\n\t\t- branch work updated 2025-02-06 00:00:00 +0000 UTC\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t\t  https://go.dev/cl/1234\n\t")
}

function test_pending_reply(mutable srv: &GerritServer, mutable id: string, mutable rev: string, mutable status: string, mutable unresolved: integer) {
    srv.set_json(id, ((((((("{\n\t\t\"id\": \"proj~main~" + id) + "\",\n\t\t\"project\": \"proj\",\n\t\t\"current_revision\": \"") + rev) + "\",\n\t\t\"status\": \"") + status) + "\",\n\t\t\"unresolved_comment_count\":") + fmt::sprint(unresolved)) + ",\n\t\t\"_number\": 1234,\n\t\t\"owner\": {\"_id\": 42},\n\t\t\"created\": \"2025-02-06 00:00:00.000000000\",\n\t\t\"labels\": {\n\t\t\t\"Code-Review\": {\n\t\t\t\t\"all\": [\n\t\t\t\t\t{\n\t\t\t\t\t\t\"_id\": 42,\n\t\t\t\t\t\t\"value\": 0\n\t\t\t\t\t},\n\t\t\t\t\t{\n\t\t\t\t\t\t\"_id\": 43,\n\t\t\t\t\t\t\"name\": \"George Opher\",\n\t\t\t\t\t\t\"value\": -2\n\t\t\t\t\t},\n\t\t\t\t\t{\n\t\t\t\t\t\t\"_id\": 44,\n\t\t\t\t\t\t\"name\": \"Grace Emlin\",\n\t\t\t\t\t\t\"value\": 1\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t},\n\t\t\t\"Trybot-Spam\": {\n\t\t\t\t\"all\": [\n\t\t\t\t\t{\n\t\t\t\t\t\t\"_account_id\": 42,\n\t\t\t\t\t\t\"name\": \"The Owner\",\n\t\t\t\t\t\t\"value\": 0\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t},\n\t\t\t\"Other-Label\": {\n\t\t\t\t\"all\": [\n\t\t\t\t\t{\n\t\t\t\t\t\t\"_id\": 43,\n\t\t\t\t\t\t\"name\": \"George Opher\",\n\t\t\t\t\t\t\"value\": 0\n\t\t\t\t\t},\n\t\t\t\t\t{\n\t\t\t\t\t\t\"_account_id\": 42,\n\t\t\t\t\t\t\"name\": \"The Owner\",\n\t\t\t\t\t\t\"value\": 2\n\t\t\t\t\t}\n\t\t\t\t]\n\t\t\t}\n\t\t}\n\t}")
}

function test_pending(mutable t: &testing::T, mutable want: string) {
    t.helper()
    test_pending_args(t, nil, want)
}

function test_pending_args(mutable t: &testing::T, mutable args: [string], mutable want: string) {
    t.helper()
    if not auth.initialized {
        auth.initialized = true
        auth.host = "gerrit.fake"
        auth.user = "not-a-user"
        defer function() {
            auth.initialized = false
            auth.host = ""
            auth.user = ""
        }()
    }
    want = strings::replace(want, "\n\t", "\n", -1)
    want = strings::replace(want, "\n\t", "\n", -1)
    want = strings::trim_prefix(want, "\n")
    test_main(t, ([string]) { "pending" }.extend(args)...)
    let mutable out = test_stdout.bytes()
    out = regexp::must_compile("\\b[0-9a-f]{7}\\b").replace_all_literal(out, ("REVHASH" as [byte]))
    out = regexp::must_compile("\\b127\\.0\\.0\\.1:\\d+\\b").replace_all_literal(out, ("127.0.0.1:PORT" as [byte]))
    out = regexp::must_compile("(?m)[ \\t]+$").replace_all_literal(out, nil)
    if (out as string) != want {
        t.errorf("invalid pending output:\n%s\nwant:\n%s", out, want)
        {
            let (mutable d, mutable err) = diff((want as [byte]), out)
            if err == nil {
                t.errorf("diff want actual:\n%s", d)
            }
        }
    }
}

function diff(mutable b1: [byte], mutable b2: [byte]) -> ([byte], Error) {
    let mutable data: [byte] = nil
    let mutable err: Error = nil
    let (mutable f1, _tmp) = os::create_temp("", "gofmt")
    err = _tmp
    if err != nil {
        return (data, err)
    }
    defer os::remove(f1.name())
    defer f1.close()
    let (mutable f2, _tmp_1) = os::create_temp("", "gofmt")
    err = _tmp_1
    if err != nil {
        return (data, err)
    }
    defer os::remove(f2.name())
    defer f2.close()
    f1.write(b1)
    f2.write(b2)
    (data, err) = exec::command("diff", "-u", f1.name(), f2.name()).combined_output()
    if data.length() > 0 {
        err = nil
    }
    return (data, err)
}
