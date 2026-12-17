// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import testing

export function test_mail(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable h = current_branch().pending()[0].short_hash
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    test_main(t, "mail")
    test_ran(t, "git push -q origin HEAD:refs/for/main", "git tag --no-sign -f work.mailed " + h)
}

export function test_do_not_mail(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    trun(t, gt.client, "git", "commit", "--amend", "-m", "This is my commit.\n\nDO NOT MAIL\n")
    test_main_died(t, "mail")
    test_printed_stderr(t, "DO NOT MAIL")
    trun(t, gt.client, "git", "commit", "--amend", "-m", "fixup! This is my commit.")
    test_main_died(t, "mail")
    test_printed_stderr(t, "fixup! commit")
    trun(t, gt.client, "git", "commit", "--amend", "-m", "squash! This is my commit.")
    test_main_died(t, "mail")
    test_printed_stderr(t, "squash! commit")
    trun(t, gt.client, "git", "commit", "--amend", "-m", "This is my commit.\n\nDO NOT MAIL\n")
    gt.work(t)
    test_main_died(t, "mail", "HEAD")
    test_printed_stderr(t, "DO NOT MAIL")
}

export function test_do_not_mail_temp_files(mutable t: &testing::T) {
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    let mutable test_file = function(mutable file: string) {
        let mutable gt = new_git_test(t)
        defer gt.done()
        gt.work(t)
        gt.work_file(t, file)
        test_main_died(t, "mail", "HEAD")
        test_printed_stderr(t, "cannot mail temporary")
    }
    test_file("vim-backup.go~")
    test_file("#emacs-auto-save.go#")
    test_file(".#emacs-lock.go")
    let mutable gt_1 = new_git_test(t)
    defer gt_1.done()
    gt_1.work(t)
    gt_1.work_file(t, "backup~")
    gt_1.work(t)
    test_main_died(t, "mail", "HEAD")
    test_printed_stderr(t, "cannot mail temporary")
}

export function test_mail_non_printables(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    trun(t, gt.client, "git", "commit", "--amend", "-m", "This is my commit.\x10\n\n")
    test_main_died(t, "mail")
    test_printed_stderr(t, "message with non-printable")
    trun(t, gt.client, "git", "commit", "--amend", "-m", "Printable unicode: \u263A \u0020. Spaces: \v \f \r \t\n\n")
    test_main(t, "mail", "HEAD")
}

export function test_mail_git_hub(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    trun(t, gt.client, "git", "config", "remote.origin.url", "https://github.com/golang/go")
    test_main_died(t, "mail")
    test_printed_stderr(t, "git origin must be a Gerrit host, not GitHub: https://github.com/golang/go")
}

export function test_mail_ambiguous_revision(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    t.logf("creating file that conflicts with revision parameter")
    let mutable b = current_branch()
    mkdir(t, gt.client + "/origin")
    write(t, ((gt.client + "/") + b.branchpoint()) + "..HEAD", "foo", 0644)
    test_main(t, "mail", "-diff")
}

export function test_mail_multiple(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable srv = new_gerrit_server(t)
    defer srv.done()
    gt.work(t)
    gt.work(t)
    gt.work(t)
    test_main_died(t, "mail")
    test_printed_stderr(t, "cannot mail: multiple changes pending")
    let mutable h = current_branch().pending()[1].short_hash
    test_main(t, "mail", "HEAD^")
    test_ran(t, ("git push -q origin " + h) + ":refs/for/main", "git tag --no-sign -f work.mailed " + h)
    h = current_branch().pending()[0].short_hash
    test_main(t, "mail", "HEAD")
    test_ran(t, "git push -q origin HEAD:refs/for/main", "git tag --no-sign -f work.mailed " + h)
}

let reviewer_log = ([string]) { "Fake 1 <r1@fake.com>", "Fake 1 <r1@fake.com>", "Fake 1 <r1@fake.com>", "Reviewer 1 <r1@golang.org>", "Reviewer 1 <r1@golang.org>", "Reviewer 1 <r1@golang.org>", "Reviewer 1 <r1@golang.org>", "Reviewer 1 <r1@golang.org>", "Other <other@golang.org>", "<anon@golang.org>", "Reviewer 2 <r2@new.example>", "Reviewer 2 <r2@old.example>", "Reviewer 2 <r2@old.example>", "Reviewer 2 <r2@old.example>" }

export function test_mail_short(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    for (i, addr) in reviewer_log {
        write(t, gt.server + "/file", fmt::sprintf("v%d", i), 0644)
        trun(t, gt.server, "git", "commit", "-a", "-m", ("msg\n\nReviewed-by: " + addr) + "\n")
    }
    trun(t, gt.client, "git", "pull")
    gt.work(t)
    let mutable h = current_branch().pending()[0].short_hash
    test_main(t, "mail")
    test_ran(t, "git push -q origin HEAD:refs/for/main", "git tag --no-sign -f work.mailed " + h)
    test_main(t, "mail", "-r", "r1")
    test_ran(t, "git push -q origin HEAD:refs/for/main%r=r1@golang.org", "git tag --no-sign -f work.mailed " + h)
    test_main(t, "mail", "-r", "other,anon", "-cc", "r1,full@email.com")
    test_ran(t, "git push -q origin HEAD:refs/for/main%r=other@golang.org,r=anon@golang.org,cc=r1@golang.org,cc=full@email.com", "git tag --no-sign -f work.mailed " + h)
    test_main_died(t, "mail", "-r", "other", "-r", "anon,r1,missing")
    test_printed_stderr(t, "unknown reviewer: missing")
    let mutable orig = short_opt_out
    defer function() {
        short_opt_out = orig
    }()
    short_opt_out = ({string: boolean}) { "r2@old.example": true }
    test_main(t, "mail", "-r", "r2")
    test_ran(t, "git push -q origin HEAD:refs/for/main%r=r2@new.example", "git tag --no-sign -f work.mailed " + h)
}

export function test_wip(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable h = current_branch().pending()[0].short_hash
    test_main(t, "mail", "-wip")
    test_ran(t, "git push -q origin HEAD:refs/for/main%wip", "git tag --no-sign -f work.mailed " + h)
}

export function test_mail_topic(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable h = current_branch().pending()[0].short_hash
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    test_main_died(t, "mail", "-topic", "contains,comma")
    test_printed_stderr(t, "topic may not contain a comma")
    test_main(t, "mail", "-topic", "test-topic")
    test_ran(t, "git push -q origin HEAD:refs/for/main%topic=test-topic", "git tag --no-sign -f work.mailed " + h)
}

export function test_mail_hashtag(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable h = current_branch().pending()[0].short_hash
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    test_main(t, "mail", "-hashtag", "test1,test2")
    test_ran(t, "git push -q origin HEAD:refs/for/main%hashtag=test1,hashtag=test2", "git tag --no-sign -f work.mailed " + h)
    test_main(t, "mail", "-hashtag", "")
    test_ran(t, "git push -q origin HEAD:refs/for/main", "git tag --no-sign -f work.mailed " + h)
    test_main_died(t, "mail", "-hashtag", "test1,,test3")
    test_printed_stderr(t, "hashtag may not contain empty tags")
}

export function test_mail_empty(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    auth.initialized = true
    auth.host = "gerrit.fake"
    auth.user = "not-a-user"
    defer function() {
        auth.initialized = false
        auth.host = ""
        auth.user = ""
    }()
    test_main(t, "change", "work")
    test_ran(t, "git checkout -q -b work HEAD", "git branch -q --set-upstream-to origin/main")
    t.logf("creating empty change")
    test_commit_msg = "foo: this commit will be empty"
    test_main(t, "change")
    test_ran(t, "git commit -q --allow-empty -m foo: this commit will be empty")
    let mutable h = current_branch().pending()[0].short_hash
    test_main_died(t, "mail")
    test_printed_stderr(t, ("cannot mail: commit " + h) + " is empty")
}
