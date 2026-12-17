// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import os
import runtime
import strings
import testing

export function test_submit_errors(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    t.logf("> no commit")
    test_main_died(t, "submit")
    test_printed_stderr(t, "cannot submit: no changes pending")
    write(t, gt.client + "/file1", "", 0644)
    trun(t, gt.client, "git", "add", "file1")
    trun(t, gt.client, "git", "commit", "-m", "msg\n\nDO NOT SUBMIT\n\nChange-Id: I123456789\n")
    t.logf("> do not submit")
    test_main_died(t, "submit")
    test_printed_stderr(t, "DO NOT SUBMIT")
    trun(t, gt.client, "git", "commit", "--amend", "-m", "msg\n\nChange-Id: I123456789\n")
    t.logf("> staged changes")
    write(t, gt.client + "/file1", "asdf", 0644)
    trun(t, gt.client, "git", "add", "file1")
    test_main_died(t, "submit")
    test_printed_stderr(t, "cannot submit: staged changes exist", "git status", "!git stash", "!git add", "git-codereview change")
    test_no_stdout(t)
    t.logf("> unstaged changes")
    write(t, gt.client + "/file1", "actual content", 0644)
    test_main_died(t, "submit")
    test_printed_stderr(t, "cannot submit: unstaged changes exist", "git status", "git stash", "git add", "git-codereview change")
    test_no_stdout(t)
    test_ran(t)
    trun(t, gt.client, "git", "add", "file1")
    trun(t, gt.client, "git", "commit", "--amend", "--no-edit")
    t.logf("> not found")
    test_main_died(t, "submit")
    test_printed_stderr(t, "change not found on Gerrit server")
    const ID = "I123456789"
    t.logf("> malformed json")
    srv.set_json(ID, "XXX")
    test_main_died(t, "submit")
    test_ran(t)
    test_printed_stderr(t, "malformed json response")
    t.logf("> unexpected change status")
    srv.set_json(ID, "{\"status\": \"UNEXPECTED\"}")
    test_main_died(t, "submit")
    test_ran(t)
    test_printed_stderr(t, "cannot submit: unexpected Gerrit change status \"UNEXPECTED\"")
    t.logf("> already merged")
    srv.set_json(ID, "{\"status\": \"MERGED\"}")
    test_main_died(t, "submit")
    test_ran(t)
    test_printed_stderr(t, "cannot submit: change already submitted, run 'git codereview sync'")
    t.logf("> abandoned")
    srv.set_json(ID, "{\"status\": \"ABANDONED\"}")
    test_main_died(t, "submit")
    test_ran(t)
    test_printed_stderr(t, "cannot submit: change abandoned")
    t.logf("> missing approval")
    srv.set_json(ID, "{\"status\": \"NEW\", \"labels\": {\"Code-Review\": {}, \"Color\": {\"Optional\": true}}}")
    test_main_died(t, "submit")
    test_ran(t)
    test_printed_stderr(t, "cannot submit: change missing Code-Review approval")
    t.logf("> rejection")
    srv.set_json(ID, "{\"status\": \"NEW\", \"labels\": {\"Code-Review\": {\"rejected\": {}}}}")
    test_main_died(t, "submit")
    test_ran(t)
    test_printed_stderr(t, "cannot submit: change has Code-Review rejection")
    t.logf("> submit with unexpected status")
    const NEW_JSON = "{\"status\": \"NEW\", \"labels\": {\"Code-Review\": {\"approved\": {}}}}"
    srv.set_json(ID, NEW_JSON)
    srv.set_reply("/a/changes/proj~main~I123456789/submit", GerritReply { body: ")]}'\n" + NEW_JSON })
    test_main_died(t, "submit")
    test_ran(t, "git push -q origin HEAD:refs/for/main")
    test_printed_stderr(t, "submit error: unexpected post-submit Gerrit change status \"NEW\"")
}

export function test_submit_timeout(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    gt.work(t)
    let mutable set_json = function(mutable json: string) {
        srv.set_reply("/a/changes/proj~main~I123456789", GerritReply { body: ")]}'\n" + json })
    }
    t.log("> submit with timeout")
    const SUBMITTED_JSON = "{\"status\": \"SUBMITTED\", \"mergeable\": true, \"labels\": {\"Code-Review\": {\"approved\": {}}}}"
    set_json(SUBMITTED_JSON)
    srv.set_reply("/a/changes/proj~main~I123456789/submit", GerritReply { body: ")]}'\n" + SUBMITTED_JSON })
    test_main_died(t, "submit")
    test_ran(t, "git push -q origin HEAD:refs/for/main")
    test_printed_stderr(t, "cannot submit: timed out waiting for change to be submitted by Gerrit")
}

export function test_submit(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    gt.work(t)
    trun(t, gt.client, "git", "tag", "-f", "work.mailed")
    let mutable client_head = strings::trim_space(trun(t, gt.client, "git", "log", "-n", "1", "--format=format:%H"))
    write(t, gt.server + "/file", "another change", 0644)
    trun(t, gt.server, "git", "add", "file")
    trun(t, gt.server, "git", "commit", "-m", "conflict")
    let mutable server_head = strings::trim_space(trun(t, gt.server, "git", "log", "-n", "1", "--format=format:%H"))
    t.log("> submit")
    let mutable new_json = ("{\"status\": \"NEW\", \"mergeable\": true, \"current_revision\": \"" + client_head) + "\", \"labels\": {\"Code-Review\": {\"approved\": {}}}}"
    let mutable submitted_json = ("{\"status\": \"SUBMITTED\", \"mergeable\": true, \"current_revision\": \"" + client_head) + "\", \"labels\": {\"Code-Review\": {\"approved\": {}}}}"
    let mutable merged_json = ("{\"status\": \"MERGED\", \"mergeable\": true, \"current_revision\": \"" + server_head) + "\", \"labels\": {\"Code-Review\": {\"approved\": {}}}}"
    let mutable submitted = false
    let mutable npoll = 0
    srv.set_reply("/a/changes/proj~main~I123456789", GerritReply { f: function() -> GerritReply {
        if not submitted {
            return GerritReply { body: ")]}'\n" + new_json }
        }
        {
            npoll += 1
            if npoll <= 2 {
                return GerritReply { body: ")]}'\n" + submitted_json }
            }
        }
        return GerritReply { body: ")]}'\n" + merged_json }
    } })
    srv.set_reply("/a/changes/proj~main~I123456789/submit", GerritReply { f: function() -> GerritReply {
        if submitted {
            return GerritReply { status: 409 }
        }
        submitted = true
        return GerritReply { body: ")]}'\n" + submitted_json }
    } })
    test_main(t, "submit", "-n")
    test_printed_stderr(t, "submitting")
    test_printed_stderr(t, "stopped before submit")
    test_main(t, "pending", "-c", "-l")
    test_printed_stdout(t, "(current branch)")
    test_printed_stdout(t, "Files in this change:")
    test_main(t, "submit")
    test_ran(t, "git fetch -q", ("git checkout -q -B work " + server_head) + " --")
}

export function test_submit_multiple(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    let (mutable cl1, mutable cl2) = test_submit_multiple_1(t, gt, srv)
    test_main(t, "submit", cl1.current_revision, cl2.current_revision)
}

export function test_submit_multiple_named(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    (_, _) = test_submit_multiple_1(t, gt, srv)
    test_main(t, "submit", "HEAD^", "HEAD")
}

export function test_submit_interactive(mutable t: &testing::T) {
    if runtime::GOOS == "windows" {
        t.skip("see golang.org/issue/13406")
    }
    let mutable gt = new_git_test(t)
    defer gt.done()
    os::setenv("GIT_EDITOR", ":")
    test_main(t, "submit", "-i")
    test_printed_stderr(t, "nothing to submit")
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    let (mutable cl1, mutable cl2) = test_submit_multiple_1(t, gt, srv)
    os::setenv("GIT_EDITOR", "echo > ")
    test_main(t, "submit", "-i")
    if cl1.status != "NEW" {
        t.fatalf("want cl1.Status == NEW; got %v", cl1.status)
    }
    if cl2.status != "NEW" {
        t.fatalf("want cl2.Status == NEW; got %v", cl2.status)
    }
    os::setenv("GIT_EDITOR", ("( echo " + cl1.current_revision) + "; echo; echo '# comment' ) > ")
    test_main(t, "submit", "-i")
    if cl1.status != "MERGED" {
        t.fatalf("want cl1.Status == MERGED; got %v", cl1.status)
    }
    if cl2.status != "NEW" {
        t.fatalf("want cl2.Status == NEW; got %v", cl2.status)
    }
}

function test_submit_multiple_1(mutable t: &testing::T, mutable gt: &GitTest, mutable srv: &GerritServer) -> (&GerritChange, &GerritChange) {
    write(t, gt.client + "/file1", "", 0644)
    trun(t, gt.client, "git", "add", "file1")
    trun(t, gt.client, "git", "commit", "-m", "msg\n\nChange-Id: I0000001\n")
    let mutable hash1 = strings::trim_space(trun(t, gt.client, "git", "log", "-n", "1", "--format=format:%H"))
    write(t, gt.client + "/file2", "", 0644)
    trun(t, gt.client, "git", "add", "file2")
    trun(t, gt.client, "git", "commit", "-m", "msg\n\nChange-Id: I0000002\n")
    let mutable hash2 = strings::trim_space(trun(t, gt.client, "git", "log", "-n", "1", "--format=format:%H"))
    test_main_died(t, "submit")
    test_printed_stderr(t, "cannot submit: multiple changes pending")
    let mutable cl1 = GerritChange { status: "NEW", current_revision: hash1, labels: ({string: &GerritLabel}) { "Code-Review": &GerritLabel { approved: &GerritAccount {} } } }
    let mutable cl2 = GerritChange { status: "NEW", current_revision: hash2, labels: ({string: &GerritLabel}) { "Code-Review": &GerritLabel { approved: &GerritAccount {} } } }
    srv.set_reply("/a/changes/proj~main~I0000001", GerritReply { f: function() -> GerritReply {
        return GerritReply { json: cl1 }
    } })
    srv.set_reply("/a/changes/proj~main~I0000001/submit", GerritReply { f: function() -> GerritReply {
        if cl1.status != "NEW" {
            return GerritReply { status: 409 }
        }
        cl1.status = "MERGED"
        return GerritReply { json: cl1 }
    } })
    srv.set_reply("/a/changes/proj~main~I0000002", GerritReply { f: function() -> GerritReply {
        return GerritReply { json: cl2 }
    } })
    srv.set_reply("/a/changes/proj~main~I0000002/submit", GerritReply { f: function() -> GerritReply {
        if cl2.status != "NEW" {
            return GerritReply { status: 409 }
        }
        cl2.status = "MERGED"
        return GerritReply { json: cl2 }
    } })
    return (&cl1, &cl2)
}
