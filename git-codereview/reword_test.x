// Copyright 2020 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import os
import strings
import testing

export function test_reword(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    gt.work(t)
    gt.work(t)
    trun(t, gt.client, "git", "tag", "MSG3")
    gt.work(t)
    trun(t, gt.client, "git", "tag", "MSG4")
    const FAKE_NAME = "Grace R. Emlin"
    os::setenv("GIT_AUTHOR_NAME", FAKE_NAME)
    gt.work(t)
    os::unsetenv("GIT_AUTHOR_NAME")
    write(t, gt.client + "/file", "pending work", 0644)
    test_main_died(t, "rebase-work")
    test_no_stdout(t)
    test_printed_stderr(t, "cannot rebase with uncommitted work")
    os::setenv("GIT_EDITOR", "sed -i.bak -e s/msg/MESSAGE/")
    defer os::unsetenv("GIT_EDITOR")
    test_main(t, "reword", "MSG3", "MSG4")
    test_no_stdout(t)
    test_printed_stderr(t, "editing messages (new texts logged in", (".git" + (os::PATH_SEPARATOR as string)) + "REWORD_MSGS in case of failure)")
    test_main(t, "pending", "-c", "-l", "-s")
    test_no_stderr(t)
    test_printed_stdout(t, "msg #2", "MESSAGE #3", "MESSAGE #4", "msg #5")
    test_main(t, "reword")
    test_no_stdout(t)
    test_printed_stderr(t, "editing messages (new texts logged in", (".git" + (os::PATH_SEPARATOR as string)) + "REWORD_MSGS in case of failure)")
    test_main(t, "pending", "-c", "-l", "-s")
    test_no_stderr(t)
    test_printed_stdout(t, "MESSAGE #2", "MESSAGE #3", "MESSAGE #4", "MESSAGE #5")
    let mutable out = trun(t, gt.client, "git", "log", "-n1")
    if not strings::contains(out, FAKE_NAME) {
        t.fatalf("reword lost author name (%s):\n%s", FAKE_NAME, out)
    }
    write(t, gt.client + "/codereview.cfg", "issuerepo: my/issues\ngerrit: on\n", 0644)
    os::setenv("GIT_EDITOR", "sed -i.bak -e 's/Change-Id:.*/Fixes #12345/'")
    test_main(t, "reword", "HEAD")
    out = trun(t, gt.client, "git", "log", "-n1", "HEAD")
    if not strings::contains(out, "Fixes my/issues#12345") or not strings::contains(out, "Change-Id:") {
        t.fatalf("reword single commit did not run commit message hook:\n%s", out)
    }
    trun(t, gt.client, "git", "reset", "--hard", "MSG4")
    test_main(t, "reword")
    out = trun(t, gt.client, "git", "log", "-n1", "HEAD")
    if not strings::contains(out, "Fixes my/issues#12345") or not strings::contains(out, "Change-Id:") {
        t.fatalf("reword multiple commits did not run commit message hook:\n%s", out)
    }
}
