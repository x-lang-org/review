// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import encoding.json
import flag
import fmt
import os
import strings

function cmd_sync(mutable args: [string]) {
    expect_zero_args(args, "sync")
    let mutable b = current_branch()
    b.need_origin_branch("sync")
    let mutable id: string = ""
    {
        let mutable work = b.pending()
        if work.length() > 0 {
            id = work[0].change_id
        }
    }
    if (b.pending().length() > 0) and have_gerrit() {
        let (_, mutable err) = cmd_output_err("git", "config", "--local", "advice.statusHints")
        if err != nil {
            run("git", "config", "--local", "advice.statusHints", "false")
        }
    }
    check_staged("sync")
    check_unstaged("sync")
    if *verbose > 1 {
        run("git", "-c", "advice.skippedCherryPicks=false", "pull", "-q", "-r", "-v", "origin", strings::trim_prefix(b.origin_branch(), "origin/"))
    } else {
        run("git", "-c", "advice.skippedCherryPicks=false", "pull", "-q", "-r", "origin", strings::trim_prefix(b.origin_branch(), "origin/"))
    }
    b = current_branch()
    if (b.pending().length() == 1) and b.submitted(id) {
        run("git", "reset", b.branchpoint())
    }
}

function check_staged(mutable cmd: string) {
    if has_staged_changes() {
        dief(("cannot %s: staged changes exist\n" + "\trun 'git status' to see changes\n") + "\trun 'git-codereview change' to commit staged changes", cmd)
    }
}

function check_unstaged(mutable cmd: string) {
    if has_unstaged_changes() {
        dief((("cannot %s: unstaged changes exist\n" + "\trun 'git status' to see changes\n") + "\trun 'git stash' to save unstaged changes\n") + "\trun 'git add' and 'git-codereview change' to commit staged changes", cmd)
    }
}

struct SyncBranchStatus {
    export local: string,
    export parent: string,
    export branch: string,
    export parent_hash: string,
    export branch_hash: string,
    export conflicts: [string],
}

function sync_branch_status_file() -> string {
    return git_path("codereview-sync-branch-status")
}

function read_sync_branch_status() -> &SyncBranchStatus {
    let (mutable data, mutable err) = os::read_file(sync_branch_status_file())
    if err != nil {
        dief("cannot sync-branch: reading status: %v", err)
    }
    let mutable status = &SyncBranchStatus {}
    err = json::unmarshal(data, status)
    if err != nil {
        dief("cannot sync-branch: reading status: %v", err)
    }
    return status
}

function write_sync_branch_status(mutable status: &SyncBranchStatus) {
    let (mutable js, mutable err) = json::marshal_indent(status, "", "\t")
    if err != nil {
        dief("cannot sync-branch: writing status: %v", err)
    }
    {
        let mutable err_1 = os::write_file(sync_branch_status_file(), js, 0666)
        if err_1 != nil {
            dief("cannot sync-branch: writing status: %v", err_1)
        }
    }
}

function cmd_sync_branch(mutable args: [string]) {
    os::setenv("GIT_EDITOR", ":")
    os::setenv("GIT_GOFMT_HOOK", "off")
    let mutable cont: boolean = false
    let mutable merge_back_to_parent: boolean = false
    flags.bool_var(&cont, "continue", false, "continue after merge conflicts")
    flags.bool_var(&merge_back_to_parent, "merge-back-to-parent", false, "for shutting down the dev branch")
    flags.parse(args)
    if flag::args().length() > 0 {
        fmt::fprintf(stderr(), "Usage: %s sync-branch %s [-continue]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    let mutable parent = config()["parent-branch"]
    if parent == "" {
        dief("cannot sync-branch: codereview.cfg does not list parent-branch")
    }
    let mutable branch = config()["branch"]
    if parent == "" {
        dief("cannot sync-branch: codereview.cfg does not list branch")
    }
    let mutable b = current_branch()
    if b.detached_head() {
        dief("cannot sync-branch: on detached head")
    }
    if b.pending().length() > 0 {
        dief("cannot sync-branch: pending changes exist\n" + "\trun 'git codereview pending' to see them")
    }
    if cont {
        if merge_back_to_parent {
            dief("cannot use -continue with -merge-back-to-parent")
        }
        {
            let (_, mutable err) = os::stat(sync_branch_status_file())
            if err != nil {
                dief("cannot sync-branch -continue: no pending sync-branch status file found")
            }
        }
        sync_branch_continue(SYNC_BRANCH_CONTINUE_FLAG, b, read_sync_branch_status())
        return
    }
    {
        let (_, mutable err_1) = cmd_output_err("git", "rev-parse", "--abbrev-ref", "MERGE_HEAD")
        if err_1 == nil {
            die_pending_merge("sync-branch")
        }
    }
    check_staged("sync")
    check_unstaged("sync")
    cmd_sync(nil)
    let mutable quiet = "-q"
    if *verbose > 0 {
        quiet = "-v"
    }
    run("git", "fetch", quiet, "origin", (("refs/heads/" + parent) + ":refs/remotes/origin/") + parent)
    let mutable status = &SyncBranchStatus { local: b.name, parent: parent, parent_hash: git_hash("origin/" + parent), branch: branch, branch_hash: git_hash("origin/" + branch) }
    write_sync_branch_status(status)
    let (mutable parent_hash, mutable err_2) = cmd_output_err("git", "rev-parse", "origin/" + parent)
    if err_2 != nil {
        dief("cannot sync-branch: cannot resolve origin/%s: %v\n%s", parent, err_2, parent_hash)
    }
    let (mutable branch_hash, _tmp) = cmd_output_err("git", "rev-parse", "origin/" + branch)
    err_2 = _tmp
    if err_2 != nil {
        dief("cannot sync-branch: cannot resolve origin/%s: %v\n%s", branch, err_2, branch_hash)
    }
    parent_hash = trim(parent_hash)
    branch_hash = trim(branch_hash)
    if merge_back_to_parent {
        let mutable other = cmd_output("git", "log", "--format=format:+ %cd %h %s", "--date=short", (("origin/" + branch) + "..origin/") + parent)
        if other != "" {
            dief("cannot sync-branch --merge-back-to-parent: parent has new commits.\n" + "\trun 'git codereview sync-branch' to bring them into this branch first:\n%s", other)
        }
    }
    if merge_back_to_parent {
        run("git", "reset", "--hard", "origin/" + parent)
        (_, err_2) = cmd_output_err("git", "merge", "--no-ff", "origin/" + branch)
    } else {
        (_, err_2) = cmd_output_err("git", "merge", "--no-ff", "origin/" + parent)
    }
    let mutable what = branch_hash
    if merge_back_to_parent {
        what = parent_hash
    }
    cmd_output_dir(repo_root(), "git", "checkout", what, "--", "codereview.cfg")
    if merge_back_to_parent {
        sync_branch_continue(SYNC_BRANCH_MERGE_BACK_FLAG, b, status)
        return
    }
    if err_2 != nil {
        for s in non_blank_lines(cmd_output_dir(repo_root(), "git", "status", "-b", "--porcelain")) {
            if ((s.length() >= 4) and (s[2] == ' ')) and ((((s[0] == 'U') or (s[1] == 'U')) or (s[0..<2] == "AA")) or (s[0..<2] == "DD")) {
                status.conflicts = status.conflicts.appending(s[3..])
            }
        }
        if status.conflicts.length() == 0 {
            let mutable out: string = ""
            (out, err_2) = cmd_output_err("git", "commit", "-m", "TEMPORARY MERGE MESSAGE")
            if err_2 != nil {
                printf("git commit failed with no apparent unmerged files:\n%s\n", out)
            }
        } else {
            write_sync_branch_status(status)
        }
    }
    if err_2 != nil {
        if status.conflicts.length() == 0 {
            dief("cannot sync-branch: git merge failed but no conflicts found\n" + "(unexpected error, please ask for help!)\n\ngit status:\n%s\ngit status -b --porcelain:\n%s", cmd_output_dir(repo_root(), "git", "status"), cmd_output_dir(repo_root(), "git", "status", "-b", "--porcelain"))
        }
        dief(((("sync-branch: merge conflicts in:\n\t- %s\n\n" + "Please fix them (use 'git status' to see the list again),\n") + "then 'git add' or 'git rm' to resolve them,\n") + "and then 'git codereview sync-branch -continue' to continue.\n") + "Or run 'git merge --abort' to give up on this sync-branch.\n", strings::join(status.conflicts, "\n\t- "))
    }
    sync_branch_continue("", b, status)
}

function die_pending_merge(mutable cmd: string) {
    dief((("cannot %s: found pending merge\n" + "Run 'git codereview sync-branch -continue' if you fixed\n") + "merge conflicts after a previous sync-branch operation.\n") + "Or run 'git merge --abort' to give up on the sync-branch.\n", cmd)
}

function prefix_for(mutable branch: string) -> string {
    if strings::has_prefix(branch, "dev.") or strings::has_prefix(branch, "release-branch.") {
        return ("[" + branch) + "] "
    }
    return ""
}

const SYNC_BRANCH_CONTINUE_FLAG = " -continue"
const SYNC_BRANCH_MERGE_BACK_FLAG = " -merge-back-to-parent"

function sync_branch_continue(mutable flag_1: string, mutable b: &Branch, mutable status: &SyncBranchStatus) {
    {
        let mutable h = git_hash("origin/" + status.parent)
        if h != status.parent_hash {
            dief("cannot sync-branch%s: parent hash changed: %.7s -> %.7s", flag_1, status.parent_hash, h)
        }
    }
    {
        let mutable h_1 = git_hash("origin/" + status.branch)
        if h_1 != status.branch_hash {
            dief("cannot sync-branch%s: branch hash changed: %.7s -> %.7s", flag_1, status.branch_hash, h_1)
        }
    }
    if b.name != status.local {
        dief("cannot sync-branch%s: branch changed underfoot: %s -> %s", flag_1, status.local, b.name)
    }
    let mutable dst = status.branch
    let mutable dst_hash = status.branch_hash
    let mutable src = status.parent
    let mutable src_hash = status.parent_hash
    if flag_1 == SYNC_BRANCH_MERGE_BACK_FLAG {
        (dst, src) = (src, dst)
        (dst_hash, src_hash) = (src_hash, dst_hash)
    }
    let mutable prefix = prefix_for(dst)
    let mutable op = "merge"
    if flag_1 == SYNC_BRANCH_MERGE_BACK_FLAG {
        op = "REVERSE MERGE"
    }
    let mutable msg = fmt::sprintf("%sall: %s %s (%.7s) into %s", prefix, op, src, src_hash, dst)
    if flag_1 == SYNC_BRANCH_CONTINUE_FLAG {
        let (mutable merge_head, mutable err) = cmd_output_err("git", "rev-parse", "MERGE_HEAD")
        if err != nil {
            dief(("cannot sync-branch%s: no pending merge\n" + "If you accidentally ran 'git merge --continue' or 'git commit',\n") + "then use 'git reset --hard HEAD^' to undo.\n", flag_1)
        }
        merge_head = trim(merge_head)
        if merge_head != src_hash {
            dief("cannot sync-branch%s: MERGE_HEAD is %.7s, but origin/%s is %.7s", flag_1, merge_head, src, src_hash)
        }
        let mutable head = git_hash("HEAD")
        if head != dst_hash {
            dief("cannot sync-branch%s: HEAD is %.7s, but origin/%s is %.7s", flag_1, head, dst, dst_hash)
        }
        if has_unstaged_changes() {
            dief(("cannot sync-branch%s: unstaged changes (unresolved conflicts)\n" + "\tUse 'git status' to see them, 'git add' or 'git rm' to resolve them,\n") + "\tand then run 'git codereview sync-branch -continue' again.\n", flag_1)
        }
        run("git", "commit", "-m", msg)
    }
    cmd_output_dir(repo_root(), "git", "checkout", "origin/" + dst, "--", "codereview.cfg")
    let mutable conflict_msg = ""
    if status.conflicts.length() > 0 {
        conflict_msg = ("Conflicts:\n\n- " + strings::join(status.conflicts, "\n- ")) + "\n\n"
    }
    if flag_1 == SYNC_BRANCH_MERGE_BACK_FLAG {
        msg += fmt::sprintf((("\n\n" + "This commit is a REVERSE MERGE.\n") + "It merges %s back into its parent branch, %s.\n") + "This marks the end of development on %s.\n", status.branch, status.parent, status.branch)
    }
    msg += fmt::sprintf("\n\n%sMerge List:\n\n%s", conflict_msg, cmd_output("git", "log", "--format=format:+ %cd %h %s", "--date=short", "HEAD^1..HEAD^2"))
    run("git", "commit", "--amend", "-m", msg)
    fmt::fprintf(stderr(), "\n")
    cmd_pending(([string]) { "-c", "-l" })
    fmt::fprintf(stderr(), "\n* Merge commit created.\nRun 'git codereview mail' to send for review.\n")
    os::remove(sync_branch_status_file())
}
