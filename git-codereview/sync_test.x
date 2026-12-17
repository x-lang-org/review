// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import os
import path.filepath
import strings
import testing

export function test_sync(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_main(t, "change", "work")
    write(t, gt.client + "/file1", "", 0644)
    trun(t, gt.client, "git", "add", "file1")
    write(t, gt.client + "/file1", "actual content", 0644)
    test_main_died(t, "sync")
    test_printed_stderr(t, "cannot sync: unstaged changes exist", "git status", "git stash", "git add", "git-codereview change")
    test_no_stdout(t)
    trun(t, gt.client, "git", "add", "file1")
    test_main_died(t, "sync")
    test_printed_stderr(t, "cannot sync: staged changes exist", "git status", "!git stash", "!git add", "git-codereview change")
    test_no_stdout(t)
    trun(t, gt.client, "git", "stash")
    test_main(t, "sync")
    test_no_stdout(t)
    test_no_stderr(t)
    write(t, gt.server + "/file", "new content", 0644)
    trun(t, gt.server, "git", "add", "file")
    trun(t, gt.server, "git", "commit", "-m", "msg")
    test_main(t, "sync")
    test_no_stdout(t)
    test_no_stderr(t)
}

export function test_sync_rebase(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    trun(t, gt.client, "git", "config", "advice.skippedCherryPicks", "false")
    gt.work(t)
    gt.work(t)
    gt.work(t)
    let mutable b = current_branch()
    if b.pending().length() != 3 {
        t.fatalf("have %d pending CLs, want 3", b.pending().length())
    }
    let mutable top = b.pending()[0].hash
    test_main(t, "sync")
    test_no_stdout(t)
    test_no_stderr(t)
    b = current_branch()
    if b.pending().length() != 3 {
        t.fatalf("have %d pending CLs after no-op sync, want 3", b.pending().length())
    }
    if b.pending()[0].hash != top {
        t.fatalf("CL hashes changed during no-op sync")
    }
    gt.server_work(t)
    gt.server_work_unrelated(t, "")
    gt.server_work(t)
    test_main(t, "sync")
    test_no_stdout(t)
    test_no_stderr(t)
    b = current_branch()
    if b.pending().length() != 1 {
        t.fatalf("have %d pending CLs after submitting two, want 1", b.pending().length())
    }
    if b.pending()[0].hash == top {
        t.fatalf("CL hashes DID NOT change during sync after submit")
    }
    gt.server_work(t)
    test_main(t, "sync")
    test_no_stdout(t)
    test_no_stderr(t)
    b = current_branch()
    if b.pending().length() != 0 {
        t.fatalf("have %d pending CLs after final sync, want 0", b.pending().length())
    }
    test_main(t, "sync", "-v=true")
    test_no_stdout(t)
    test_printed_stderr(t, "git -c advice.skippedCherryPicks=false pull -q -r origin main")
    test_main(t, "sync", "-v=1")
    test_no_stdout(t)
    test_printed_stderr(t, "git -c advice.skippedCherryPicks=false pull -q -r origin main")
    test_main(t, "sync", "-v")
    test_no_stdout(t)
    test_printed_stderr(t, "git -c advice.skippedCherryPicks=false pull -q -r origin main")
    test_main(t, "sync", "-v=false")
    test_no_stdout(t)
    test_no_stderr(t)
}

export function test_branch_config(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    trun(t, gt.client, "git", "checkout", "dev.branch")
    test_main(t, "pending", "-c", "-l")
    test_printed_stdout(t, "dev.branch (current branch, tracking dev.branch)", "!+")
    trun(t, gt.client, "git", "checkout", "-b", "mywork", "HEAD^0")
    {
        let (mutable out, mutable err) = cmd_output_dir_err(gt.client, "git", "rev-parse", "--abbrev-ref", "@{u}")
        if err == nil {
            t.fatalf("git knows @{u} but should not:\n%s", out)
        }
    }
    test_main(t, "pending", "-c", "-l")
    test_printed_stdout(t, "mywork (current branch, tracking dev.branch)", "!+")
    {
        let (mutable out_1, mutable err_1) = cmd_output_dir_err(gt.client, "git", "rev-parse", "--abbrev-ref", "@{u}")
        if err_1 != nil {
            t.fatalf("git does not know @{u} but should: %v\n%s", err_1, out_1)
        } else {
            {
                out_1 = strings::trim_space(out_1)
                if out_1 != "origin/dev.branch" {
                    t.fatalf("git @{u} = %q, want %q", out_1, "origin/dev.branch")
                }
            }
        }
    }
    gt.work(t)
    test_main(t, "pending", "-c", "-l")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "mywork REVHASH..REVHASH (current branch, tracking dev.branch)", "!codereview.cfg")
    trun(t, gt.client, "git", "checkout", "-b", "mywork2", "work^0")
    gt.work(t)
    test_main(t, "pending", "-c", "-l")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "mywork2 REVHASH..REVHASH (current branch)", "!codereview.cfg")
    test_main(t, "pending", "-l")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "mywork2 REVHASH..REVHASH (current branch)", "mywork REVHASH..REVHASH (tracking dev.branch)", "work REVHASH..REVHASH\n")
}

export function test_detached_head(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    trun(t, gt.client, "git", "checkout", "HEAD^0")
    test_main(t, "pending", "-c", "-l")
    test_printed_stdout(t, "HEAD (detached, remote branch unknown)", "!+")
    test_no_stderr(t)
    for cmd in ([string]) { "sync", "branchpoint" } {
        test_main_died(t, cmd)
        test_no_stdout(t)
        test_printed_stderr(t, ("cannot " + cmd) + ": no origin branch (in detached HEAD mode)")
    }
    trun(t, gt.client, "git", "checkout", "dev.branch")
    gt.work(t)
    trun(t, gt.client, "git", "checkout", "HEAD^0")
}

export function test_sync_branch(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.server_work(t)
    gt.server_work(t)
    trun(t, gt.server, "git", "checkout", "dev.branch")
    gt.server_work_unrelated(t, "")
    gt.server_work_unrelated(t, "")
    gt.server_work_unrelated(t, "")
    trun(t, gt.server, "git", "checkout", "main")
    test_main(t, "change", "dev.branch")
    test_main(t, "sync-branch")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "[dev.branch] all: merge main (REVHASH) into dev.branch", "Merge List:", "+ DATE REVHASH msg #2", "+ DATE REVHASH")
    test_printed_stderr(t, "* Merge commit created.", "Run 'git codereview mail' to send for review.")
}

export function test_sync_branch_worktree(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.server_work(t)
    gt.server_work(t)
    trun(t, gt.server, "git", "checkout", "dev.branch")
    gt.server_work_unrelated(t, "")
    gt.server_work_unrelated(t, "")
    gt.server_work_unrelated(t, "")
    trun(t, gt.server, "git", "checkout", "main")
    let mutable wt = filepath::join(gt.tmpdir, "git-worktree")
    trun(t, gt.client, "git", "worktree", "add", "-b", "dev.branch", wt, "origin/dev.branch")
    {
        let mutable err = os::chdir(wt)
        if err != nil {
            t.fatal(err)
        }
    }
    test_main(t, "sync-branch")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "[dev.branch] all: merge main (REVHASH) into dev.branch")
}

export function test_sync_branch_merge_back(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    let mutable main_cfg = ("branch: main\n" as [byte])
    os::write_file(filepath::join(gt.server, "codereview.cfg"), main_cfg, 0666)
    trun(t, gt.server, "git", "add", "codereview.cfg")
    trun(t, gt.server, "git", "commit", "-m", "config for main", "codereview.cfg")
    gt.server_work(t)
    gt.server_work(t)
    trun(t, gt.server, "git", "checkout", "dev.branch")
    gt.server_work_unrelated(t, "work on dev.branch#1")
    gt.server_work_unrelated(t, "work on dev.branch#2")
    gt.server_work_unrelated(t, "work on dev.branch#3")
    trun(t, gt.server, "git", "checkout", "main")
    test_main(t, "change", "dev.branch")
    test_main_died(t, "sync-branch", "--merge-back-to-parent")
    test_no_stdout(t)
    test_printed_stderr(t, "parent has new commits")
    test_main(t, "sync-branch")
    test_main_died(t, "sync-branch", "--merge-back-to-parent")
    test_no_stdout(t)
    test_printed_stderr(t, "pending changes exist")
    trun(t, gt.client, "git", "push", "origin")
    let mutable dev_hash = trim(trun(t, gt.client, "git", "rev-parse", "HEAD"))
    test_main(t, "pending", "-c")
    test_printed_stdout(t, "!+")
    test_main(t, "sync-branch", "--merge-back-to-parent")
    test_printed_stdout(t, ("\n\tall: REVERSE MERGE dev.branch (" + dev_hash[..<7]) + ") into main", "This commit is a REVERSE MERGE.", "It merges dev.branch back into its parent branch, main.", "This marks the end of development on dev.branch.", "Merge List:", "msg #2", "!config for main")
    test_printed_stderr(t, "Merge commit created.")
    let (mutable data, mutable err) = os::read_file(filepath::join(gt.client, "codereview.cfg"))
    if err != nil {
        t.fatal(err)
    }
    if not bytes::equal(data, main_cfg) {
        t.fatalf("codereview.cfg not restored:\n%s", data)
    }
    test_main(t, "pending", "-c")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "dev.branch REVHASH..REVHASH (current branch)", "REVHASH (merge=REVHASH)", "Merge List:", "!config for main")
    test_main(t, "mail", "-n")
    test_no_stdout(t)
    test_printed_stderr(t, "git push -q origin HEAD:refs/for/main", "git tag --no-sign -f dev.branch.mailed")
}

export function test_sync_branch_conflict(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.server_work(t)
    gt.server_work(t)
    trun(t, gt.server, "git", "checkout", "dev.branch")
    gt.server_work(t)
    trun(t, gt.server, "git", "checkout", "main")
    test_main(t, "change", "dev.branch")
    test_main_died(t, "sync-branch")
    test_no_stdout(t)
    test_printed_stderr(t, "git-codereview: sync-branch: merge conflicts in:", "	- file", "Please fix them (use 'git status' to see the list again),", "then 'git add' or 'git rm' to resolve them,", "and then 'git codereview sync-branch -continue' to continue.", "Or run 'git merge --abort' to give up on this sync-branch.")
    let mutable test_disallowed = function(mutable cmd: [string]...) {
        t.helper()
        test_main_died(t, cmd...)
        test_no_stdout(t)
        test_printed_stderr(t, ("git-codereview: cannot " + cmd[0]) + ": found pending merge", "Run 'git codereview sync-branch -continue' if you fixed", "merge conflicts after a previous sync-branch operation.", "Or run 'git merge --abort' to give up on the sync-branch.")
    }
    test_disallowed("change", "main")
    test_disallowed("sync-branch")
    trun(t, gt.client, "git", "checkout", "HEAD", "file")
    test_disallowed("change", "main")
    test_disallowed("sync-branch")
    test_main(t, "sync-branch", "-continue")
    test_hide_rev_hashes(t)
    test_printed_stdout(t, "[dev.branch] all: merge main (REVHASH) into dev.branch", "+ REVHASH (merge=REVHASH)", "Conflicts:", "- file", "Merge List:", "+ DATE REVHASH msg #2", "+ DATE REVHASH")
    test_printed_stderr(t, "* Merge commit created.", "Run 'git codereview mail' to send for review.")
    test_main(t, "pending", "-c", "-l", "-s")
    let mutable n = strings::count(test_stdout.string(), "+")
    if n != 1 {
        t.fatalf("git pending shows %d commits, want 1:\n%s", n, test_stdout.string())
    }
    test_no_stderr(t)
    test_main(t, "mail", "-n")
    test_no_stdout(t)
    test_printed_stderr(t, "git push -q origin HEAD:refs/for/dev.branch", "git tag --no-sign -f dev.branch.mailed")
}
