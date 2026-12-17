// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import crypto.rand
import fmt
import io
import os
import path.filepath
import regexp
import strings

let hook_files = ([string]) { "commit-msg", "pre-commit" }

// installHook installs Git hooks to enforce code review conventions.
//
// auto is whether hooks are being installed automatically as part of
// running another git-codereview command, rather than an explicit
// invocation of the 'hooks' command itself.
function install_hook(mutable args: [string], mutable auto: boolean) {
    flags.parse(args)
    let mutable hooks_dir = git_path("hooks")
    let mutable existing_hooks: [string] = nil
    for hook_file in hook_files {
        let mutable filename = filepath::join(hooks_dir, hook_file)
        let mutable hook_content = fmt::sprintf(hook_script, hook_file)
        {
            let (mutable data, mutable err) = os::read_file(filename)
            if err == nil {
                let mutable old_hook_content = fmt::sprintf(old_hook_script, hook_file)
                if (data as string) == old_hook_content {
                    verbosef("removing old %v hook", hook_file)
                    if make_change() {
                        os::remove(filename)
                    }
                }
                if (hook_file == "commit-msg") and ((data as string) == old_commit_msg_hook) {
                    verbosef("removing old commit-msg hook")
                    if make_change() {
                        os::remove(filename)
                    }
                }
            }
        }
        let (_, mutable err_1) = os::stat(filename)
        if err_1 == nil {
            let (mutable data_1, mutable err_2) = os::read_file(filename)
            if err_2 != nil {
                verbosef("reading hook: %v", err_2)
            } else if (data_1 as string) != hook_content {
                verbosef("unexpected hook content in %s", filename)
                if not auto {
                    existing_hooks = existing_hooks.appending(filename)
                }
            }
            continue
        }
        if not os::is_not_exist(err_1) {
            dief("checking hook: %v", err_1)
        }
        verbosef("installing %s hook", hook_file)
        {
            let (_, mutable err_3) = os::stat(hooks_dir)
            if os::is_not_exist(err_3) {
                verbosef("creating hooks directory %s", hooks_dir)
                if make_change() {
                    {
                        let mutable err_4 = os::mkdir(hooks_dir, 0777)
                        if err_4 != nil {
                            dief("creating hooks directory: %v", err_4)
                        }
                    }
                }
            }
        }
        if make_change() {
            {
                let mutable err_5 = os::write_file(filename, (hook_content as [byte]), 0700)
                if err_5 != nil {
                    dief("writing hook: %v", err_5)
                }
            }
        }
    }
    when {
        existing_hooks.length() == 1 => {
            dief(("Hooks file %s already exists." + "\nTo install git-codereview hooks, delete that") + " file and re-run 'git-codereview hooks'.", existing_hooks[0])
        }
        existing_hooks.length() > 1 => {
            dief(("Hooks files %s already exist." + "\nTo install git-codereview hooks, delete these") + " files and re-run 'git-codereview hooks'.", strings::join(existing_hooks, ", "))
        }
    }
}

// repoRoot returns the root of the currently selected git repo, or
// worktree root if this is an alternate worktree of a repo.
function repo_root() -> string {
    return filepath::clean(trim(cmd_output("git", "rev-parse", "--show-toplevel")))
}

// gitPathDir returns the directory used by git to store temporary
// files such as COMMIT_EDITMSG, FETCH_HEAD, and such for the repo.
// For a simple git repo, this will be <root>/.git, and for an
// alternate worktree of a repo it will be in
// <root>/.git/worktrees/<worktreename>.
function git_path_dir() -> string {
    let mutable gcd = trim(cmd_output("git", "rev-parse", "--git-path", "."))
    let (mutable result, mutable err) = filepath::abs(gcd)
    if err != nil {
        dief("%v", err)
    }
    return result
}

// gitPath resolve the $GIT_DIR/path, taking in consideration
// all other path relocations, e.g. hooks for linked worktrees
// are not kept in their gitdir, but shared in the main one.
function git_path(mutable path: string) -> string {
    let mutable root = repo_root()
    let (mutable p, mutable err) = trim_err(cmd_output_err("git", "-C", root, "rev-parse", "--git-path", path))
    if err != nil {
        p = filepath::join(".git", path)
    }
    if not filepath::is_abs(p) {
        p = filepath::join(root, p)
    }
    return p
}

let hook_script = "#!/bin/sh\nexec git-codereview hook-invoke %s \"$@\"\n"

let old_hook_script = "#!/bin/sh\nexec git-review hook-invoke %s \"$@\"\n"

function cmd_hook_invoke(mutable args: [string]) {
    flags.parse(args)
    args = flags.args()
    if args.length() == 0 {
        dief("usage: git-codereview hook-invoke <hook-name> [args...]")
    }
    when args[0] is {
        "commit-msg" => {
            hook_commit_msg(args[1..])
        }
        "pre-commit" => {
            hook_pre_commit(args[1..])
        }
    }
}

let issue_ref_re = regexp::must_compile("(?P<space>\\s)(?P<ref>#\\d+\\w)")
let old_fixes_re_template = "Fixes +(issue +(%s)?#?)?(?P<issueNum>[0-9]+)"

// hookCommitMsg is installed as the git commit-msg hook.
// It adds a Change-Id line to the bottom of the commit message
// if there is not one already.
function hook_commit_msg(mutable args: [string]) {
    if args.length() != 1 {
        dief("usage: git-codereview hook-invoke commit-msg message.txt\n")
    }
    let mutable file = args[0]
    let (mutable old_data, mutable err) = os::read_file(file)
    if err != nil {
        dief("%v", err)
    }
    let mutable data = fix_commit_message(old_data)
    if not bytes::equal(data, old_data) {
        {
            let mutable err_1 = os::write_file(file, data, 0666)
            if err_1 != nil {
                dief("%v", err_1)
            }
        }
    }
}

// fixCommitMessage fixes various commit message issues,
// including adding a Change-Id line and rewriting #12345
// into repo#12345 as directed by codereview.cfg.
function fix_commit_message(mutable msg: [byte]) -> [byte] {
    let mutable data = ([byte])::with_length(0).extend(msg)
    data = strip_comments(data)
    if bytes::trim_space(data).length() == 0 {
        dief("empty commit message")
    }
    let mutable eol = bytes::index_byte(data, '\n')
    if ((eol != -1) and (data.length() > (eol + 1))) and (data[eol + 1] != '\n') {
        data = data.appending(0)
        data[eol + 1..].copy_from(data[eol..])
        data[eol + 1] = '\n'
    }
    let mutable issue_repo = config()["issuerepo"]
    if issue_repo != "" {
        data = issue_ref_re.replace_all(data, ((("${space}" + issue_repo) + "${ref}") as [byte]))
    }
    let mutable old_fixes_re = regexp::must_compile(fmt::sprintf(old_fixes_re_template, regexp::quote_meta(issue_repo)))
    data = old_fixes_re.replace_all(data, ((("Fixes " + issue_repo) + "#${issueNum}") as [byte]))
    if have_gerrit() {
        let mutable n_change_id = bytes::count(data, ("\nChange-Id: " as [byte]))
        if n_change_id > 1 {
            dief("multiple Change-Id lines")
        }
        if n_change_id == 0 {
            data = bytes::trim_right(data, "\n")
            let mutable sep = "\n\n"
            if ends_with_metadata_line(data) {
                sep = "\n"
            }
            data = data.extend(fmt::sprintf("%sChange-Id: I%x\n", sep, random_bytes()))
        }
        let mutable b = current_branch()
        let mutable branch = strings::trim_prefix(b.origin_branch(), "origin/")
        if strings::has_prefix(branch, "dev.") or strings::has_prefix(branch, "release-branch.") {
            let mutable prefix = ("[" + branch) + "] "
            if not bytes::has_prefix(data, (prefix as [byte])) and not is_fixup(data) {
                data = ((prefix + (data as string)) as [byte])
            }
        }
    }
    return data
}

// randomBytes returns 20 random bytes suitable for use in a Change-Id line.
function random_bytes() -> [byte] {
    let mutable id: [byte; 20] = ([byte; 20])::zero()
    {
        let (_, mutable err) = io::read_full(rand::reader, id[..])
        if err != nil {
            dief("generating Change-Id: %v", err)
        }
    }
    return id[..]
}

let metadata_line_re = regexp::must_compile("^[a-zA-Z0-9-]+: ")

// endsWithMetadataLine reports whether the given commit message ends with a
// metadata line such as "Bug: #42" or "Signed-off-by: Al <al@example.com>".
function ends_with_metadata_line(mutable msg: [byte]) -> boolean {
    let mutable i = bytes::last_index_byte(msg, '\n')
    return (i >= 0) and metadata_line_re.match(msg[i + 1..])
}

let fixup_bang = ("fixup!" as [byte])
let squash_bang = ("squash!" as [byte])
let ignore_below = ("\n# ------------------------ >8 ------------------------\n" as [byte])

// isFixup reports whether text is a Git fixup! or squash! commit,
// which must not have a prefix.
function is_fixup(mutable text: [byte]) -> boolean {
    return bytes::has_prefix(text, fixup_bang) or bytes::has_prefix(text, squash_bang)
}

// stripComments strips lines that begin with "#" and removes the
// "everything below will be removed" section containing the diff when
// using commit --verbose.
function strip_comments(mutable in: [byte]) -> [byte] {
    {
        let mutable i = bytes::index(in, ignore_below)
        if i >= 0 {
            in = in[..<i + 1]
        }
    }
    return regexp::must_compile("(?m)^#.*\\n").replace_all(in, nil)
}

// hookPreCommit is installed as the git pre-commit hook.
// It prevents commits to the master branch.
// It checks that the Go files added, copied, or modified by
// the change are gofmt'd, and if not it prints gofmt instructions
// and exits with nonzero status.
function hook_pre_commit(mutable args: [string]) {
    hook_gofmt()
}

function hook_gofmt() {
    if os::getenv("GIT_GOFMT_HOOK") == "off" {
        fmt::fprintf(stderr(), "git-codereview pre-commit gofmt hook disabled by $GIT_GOFMT_HOOK=off\n")
        return
    }
    let (mutable files, mutable stderr_1) = run_gofmt(GOFMT_PRE_COMMIT)
    if stderr_1 != "" {
        let mutable msgf = printf
        if files.length() == 0 {
            msgf = dief
        }
        msgf("gofmt reported errors:\n\t%s", strings::replace(strings::trim_space(stderr_1), "\n", "\n\t", -1))
    }
    if files.length() == 0 {
        return
    }
    dief("gofmt needs to format these files (run 'git codereview gofmt'):\n\t%s", strings::join(files, "\n\t"))
}

// This is NOT USED ANYMORE.
// It is here only for comparing against old commit-hook files.
let old_commit_msg_hook = ((((((((((((((((((((((("#!/bin/sh\n# From Gerrit Code Review 2.2.1\n#\n# Part of Gerrit Code Review (http://code.google.com/p/gerrit/)\n#\n# Copyright (C) 2009 The Android Open Source Project\n#\n# Licensed under the Apache License, Version 2.0 (the \"License\");\n# you may not use this file except in compliance with the License.\n# You may obtain a copy of the License at\n#\n# http://www.apache.org/licenses/LICENSE-2.0\n#\n# Unless required by applicable law or agreed to in writing, software\n# distributed under the License is distributed on an \"AS IS\" BASIS,\n# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.\n# See the License for the specific language governing permissions and\n# limitations under the License.\n#\n\nCHANGE_ID_AFTER=\"Bug|Issue\"\nMSG=\"$1\"\n\n# Check for, and add if missing, a unique Change-Id\n#\nadd_ChangeId() {\n\tclean_message=" + "`") + "sed -e '\n\t\t/^diff --git a\\/.*/{\n\t\t\ts///\n\t\t\tq\n\t\t}\n\t\t/^Signed-off-by:/d\n\t\t/^#/d\n\t' \"$MSG\" | git stripspace") + "`") + "\n\tif test -z \"$clean_message\"\n\tthen\n\t\treturn\n\tfi\n\n\tif grep -i '^Change-Id:' \"$MSG\" >/dev/null\n\tthen\n\t\treturn\n\tfi\n\n\tid=") + "`") + "_gen_ChangeId") + "`") + "\n\tperl -e '\n\t\t$MSG = shift;\n\t\t$id = shift;\n\t\t$CHANGE_ID_AFTER = shift;\n\n\t\tundef $/;\n\t\topen(I, $MSG); $_ = <I>; close I;\n\t\ts|^diff --git a/.*||ms;\n\t\ts|^#.*$||mg;\n\t\texit unless $_;\n\n\t\t@message = split /\\n/;\n\t\t$haveFooter = 0;\n\t\t$startFooter = @message;\n\t\tfor($line = @message - 1; $line >= 0; $line--) {\n\t\t\t$_ = $message[$line];\n\n\t\t\tif (/^[a-zA-Z0-9-]+:/ && !m,^[a-z0-9-]+://,) {\n\t\t\t\t$haveFooter++;\n\t\t\t\tnext;\n\t\t\t}\n\t\t\tnext if /^[ []/;\n\t\t\t$startFooter = $line if ($haveFooter && /^\\r?$/);\n\t\t\tlast;\n\t\t}\n\n\t\t@footer = @message[$startFooter+1..@message];\n\t\t@message = @message[0..$startFooter];\n\t\tpush(@footer, \"\") unless @footer;\n\n\t\tfor ($line = 0; $line < @footer; $line++) {\n\t\t\t$_ = $footer[$line];\n\t\t\tnext if /^($CHANGE_ID_AFTER):/i;\n\t\t\tlast;\n\t\t}\n\t\tsplice(@footer, $line, 0, \"Change-Id: I$id\");\n\n\t\t$_ = join(\"\\n\", @message, @footer);\n\t\topen(O, \">$MSG\"); print O; close O;\n\t' \"$MSG\" \"$id\" \"$CHANGE_ID_AFTER\"\n}\n_gen_ChangeIdInput() {\n\techo \"tree ") + "`") + "git write-tree") + "`") + "\"\n\tif parent=") + "`") + "git rev-parse HEAD^0 2>/dev/null") + "`") + "\n\tthen\n\t\techo \"parent $parent\"\n\tfi\n\techo \"author ") + "`") + "git var GIT_AUTHOR_IDENT") + "`") + "\"\n\techo \"committer ") + "`") + "git var GIT_COMMITTER_IDENT") + "`") + "\"\n\techo\n\tprintf '%s' \"$clean_message\"\n}\n_gen_ChangeId() {\n\t_gen_ChangeIdInput |\n\tgit hash-object -t commit --stdin\n}\n\n\nadd_ChangeId\n"
