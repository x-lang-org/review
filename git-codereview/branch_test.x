// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import path.filepath
import reflect
import strings
import testing

export function test_current_branch(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    t.logf("on main")
    check_current_branch(t, "main", "origin/main", false, "", "")
    t.logf("on newbranch")
    trun(t, gt.client, "git", "checkout", "--no-track", "-b", "newbranch")
    check_current_branch(t, "newbranch", "origin/main", false, "", "")
    t.logf("making change")
    write(t, gt.client + "/file", "i made a change", 0644)
    trun(t, gt.client, "git", "commit", "-a", "-m", "My change line.\n\nChange-Id: I0123456789abcdef0123456789abcdef\n")
    check_current_branch(t, "newbranch", "origin/main", true, "I0123456789abcdef0123456789abcdef", "My change line.")
    t.logf("on dev.branch")
    trun(t, gt.client, "git", "checkout", "-t", "-b", "dev.branch", "origin/dev.branch")
    check_current_branch(t, "dev.branch", "origin/dev.branch", false, "", "")
    t.logf("on newdev")
    trun(t, gt.client, "git", "checkout", "-t", "-b", "newdev", "origin/dev.branch")
    check_current_branch(t, "newdev", "origin/dev.branch", false, "", "")
    t.logf("making change")
    write(t, gt.client + "/file", "i made another change", 0644)
    trun(t, gt.client, "git", "commit", "-a", "-m", "My other change line.\n\nChange-Id: I1123456789abcdef0123456789abcdef\n")
    check_current_branch(t, "newdev", "origin/dev.branch", true, "I1123456789abcdef0123456789abcdef", "My other change line.")
    t.logf("detached head mode")
    trun(t, gt.client, "git", "checkout", "main^0")
    check_current_branch(t, "HEAD", "", false, "", "")
    trun(t, gt.client, "git", "checkout", "dev.branch^0")
    check_current_branch(t, "HEAD", "origin/dev.branch", false, "", "")
}

function check_current_branch(mutable t: &testing::T, mutable name: string, mutable origin: string, mutable has_pending: boolean, mutable change_id: string, mutable subject: string) {
    t.helper()
    let mutable b = current_branch()
    if b.name != name {
        t.errorf("b.Name = %q, want %q", b.name, name)
    }
    {
        let mutable x = b.origin_branch()
        if x != origin {
            t.errorf("b.OriginBranch() = %q, want %q", x, origin)
        }
    }
    {
        let mutable x_1 = b.has_pending_commit()
        if x_1 != has_pending {
            t.errorf("b.HasPendingCommit() = %v, want %v", x_1, has_pending)
        }
    }
    {
        let mutable work = b.pending()
        if work.length() > 0 {
            let mutable c = work[0]
            {
                let mutable x_2 = c.change_id
                if x_2 != change_id {
                    t.errorf("b.Pending()[0].ChangeID = %q, want %q", x_2, change_id)
                }
            }
            {
                let mutable x_3 = c.subject
                if x_3 != subject {
                    t.errorf("b.Pending()[0].Subject = %q, want %q", x_3, subject)
                }
            }
        }
    }
}

export function test_local_branches(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    t.logf("on main")
    check_local_branches(t, "main")
    t.logf("on dev branch")
    trun(t, gt.client, "git", "checkout", "-b", "newbranch")
    check_local_branches(t, "main", "newbranch")
    t.logf("detached head mode")
    trun(t, gt.client, "git", "checkout", "HEAD^0")
    check_local_branches(t, "HEAD", "main", "newbranch")
    t.logf("worktree")
    let mutable wt = filepath::join(gt.tmpdir, "git-worktree")
    trun(t, gt.client, "git", "worktree", "add", "-b", "wtbranch", wt)
    check_local_branches(t, "HEAD", "main", "newbranch", "wtbranch")
}

function check_local_branches(mutable t: &testing::T, mutable want: [string]...) {
    let mutable names: [string] = nil
    let mutable branches = local_branches()
    for b in branches {
        names = names.appending(b.name)
    }
    if not reflect::deep_equal(names, want) {
        t.errorf("LocalBranches() = %v, want %v", names, want)
    }
}

export function test_ambiguous_revision(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    t.logf("creating file paths that conflict with revision parameters")
    mkdir(t, gt.client + "/origin")
    write(t, gt.client + "/origin/main..work", "Uh-Oh! SpaghettiOs", 0644)
    mkdir(t, gt.client + "/work..origin")
    write(t, gt.client + "/work..origin/main", "Be sure to drink your Ovaltine", 0644)
    let mutable b = current_branch()
    b.submitted("I123456789")
}

export function test_branchpoint(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable hash = strings::trim_space(trun(t, gt.client, "git", "rev-parse", "HEAD"))
    {
        let mutable i = 0
        while i < 4 {
            test_main(t, "branchpoint")
            t.logf("numCommits=%d", i)
            test_printed_stdout(t, hash)
            test_no_stderr(t)
            gt.work(t)
            i += 1
        }
    }
}

export function test_rebase_work(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable hash = strings::trim_space(trun(t, gt.client, "git", "rev-parse", "HEAD"))
    test_main_died(t, "rebase-work", "-n")
    test_printed_stderr(t, "no pending work")
    write(t, gt.client + "/file", "uncommitted", 0644)
    test_main_died(t, "rebase-work", "-n")
    test_printed_stderr(t, "cannot rebase with uncommitted work")
    gt.work(t)
    {
        let mutable i = 0
        while i < 4 {
            test_main(t, "rebase-work", "-n")
            t.logf("numCommits=%d", i)
            test_printed_stderr(t, "git rebase -i " + hash)
            gt.work(t)
            i += 1
        }
    }
}

export function test_branchpoint_merge(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    write(t, gt.server + "/file", "more work", 0644)
    trun(t, gt.server, "git", "commit", "-m", "work", "file")
    trun(t, gt.client, "git", "checkout", "main")
    trun(t, gt.client, "git", "pull")
    let mutable hash = strings::trim_space(trun(t, gt.client, "git", "rev-parse", "HEAD"))
    trun(t, gt.client, "git", "merge", "-m", "merge", "origin/dev.branch")
    trun(t, gt.client, "git", "rm", "codereview.cfg")
    trun(t, gt.client, "git", "commit", "-m", "rm codereview.cfg")
    let mutable bp = current_branch().branchpoint()
    if bp != hash {
        t.logf("branches:\n%s", trun(t, gt.client, "git", "branch", "-a", "-v"))
        t.logf("log:\n%s", trun(t, gt.client, "git", "log", "--graph", "--decorate"))
        t.logf("log origin/main..HEAD:\n%s", trun(t, gt.client, "git", "log", "origin/main..HEAD"))
        t.fatalf("branchpoint=%q, want %q", bp, hash)
    }
}
