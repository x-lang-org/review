// Copyright 2020 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import fmt
import os
import path.filepath
import strings

function cmd_reword(mutable args: [string]) {
    flags.usage = function() {
        fmt::fprintf(stderr(), "Usage: %s reword %s [commit...]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    flags.parse(args)
    args = flags.args()
    let mutable b = current_branch()
    let mutable pending = b.pending()
    if pending.length() == 0 {
        dief("reword: no commits pending")
    }
    if b.name == "HEAD" {
        dief("reword: no current branch")
    }
    let mutable last: &Commit = nil
    {
        let mutable i = pending.length() - 1
        while i >= 0 {
            let mutable c = pending[i]
            if (last != nil) and not c.has_parent(last.hash) {
                dief("internal error: confused about pending commit graph: parent %.7s vs %.7s", last.hash, c.parents)
            }
            last = c
            i -= 1
        }
    }
    let mutable head_state = function() -> (string, string) {
        let mutable head: string = ""
        let mutable branch: string = ""
        head = trim(cmd_output("git", "rev-parse", "HEAD"))
        for line in non_blank_lines(cmd_output("git", "branch", "-l")) {
            if strings::has_prefix(line, "* ") {
                branch = trim(line[1..])
                (head, branch) = (head, branch)
                return (head, branch)
            }
        }
        dief("internal error: cannot find current branch")
        panic("unreachable")
    }
    let (mutable head_1, mutable branch_1) = head_state()
    if head_1 != last.hash {
        dief("internal error: confused about pending commit graph: HEAD vs parent: %.7s vs %.7s", head_1, last.hash)
    }
    if branch_1 != b.name {
        dief("internal error: confused about pending commit graph: branch name %s vs %s", branch_1, b.name)
    }
    let mutable cs: [&Commit] = nil
    let mutable new_msg = ({&Commit: string})::new()
    if args.length() == 0 {
        for c_1 in pending {
            cs = cs.appending(c_1)
        }
    } else {
        for arg in args {
            let mutable c_2 = b.commit_by_rev("reword", arg)
            cs = cs.appending(c_2)
        }
    }
    for c_3 in cs {
        new_msg[c_3] = ""
    }
    let mutable buf: bytes::Buffer = bytes::Buffer {}
    let mutable save_file = filepath::join(git_path_dir(), "REWORD_MSGS")
    let mutable save_buf = function() {
        {
            let mutable err = os::write_file(save_file, buf.bytes(), 0666)
            if err != nil {
                dief("cannot save messages: %v", err)
            }
        }
    }
    save_buf()
    printf("editing messages (new texts logged in %s in case of failure)", save_file)
    let mutable note = "edited messages saved in " + save_file
    if cs.length() == 1 {
        let mutable c_4 = cs[0]
        let mutable edited = editor(c_4.message)
        if edited == "" {
            dief("edited message is empty")
        }
        new_msg[c_4] = (fix_commit_message((edited as [byte])) as string)
        fmt::fprintf(&buf, "# %s\n\n%s\n\n", c_4.subject, edited)
        save_buf()
    } else {
        let mutable ed: bytes::Buffer = bytes::Buffer {}
        ed.write_string(reword_prolog)
        let mutable by_hash = ({string: &Commit})::new()
        for c_5 in cs {
            if strings::has_prefix(c_5.message, "# ") or strings::contains(c_5.message, "\n# ") {
                dief("commit %.7s has a message line beginning with # - cannot reword with other commits", c_5.hash)
            }
            let mutable hash = c_5.hash[..<7]
            by_hash[hash] = c_5
            fmt::fprintf(&ed, "\n\n# %s %s\n\n%s\n", hash, c_5.subject, c_5.message)
        }
        let mutable edited_1 = editor(ed.string())
        if edited_1 == "" {
            dief("edited text is empty")
        }
        buf.write_string(edited_1)
        save_buf()
        for (i_1, text) in strings::split("\n" + edited_1, "\n# ") {
            if i_1 == 0 {
                continue
            }
            text = "# " + text
            let (mutable hdr, mutable body, _) = strings::cut(text, "\n")
            while body != "" {
                let (mutable line_1, mutable rest, _) = strings::cut(body, "\n")
                if line_1 != "" {
                    break
                }
                body = rest
            }
            body = strings::trim_right(body, " \t\n")
            if body != "" {
                body += "\n"
            }
            let mutable f = strings::fields(hdr)
            if f.length() < 2 {
                dief("edited text has # line with no commit hash\n%s", note)
            }
            let mutable c_6 = by_hash[f[1]]
            if c_6 == nil {
                dief("cannot find commit for header: %s\n%s", strings::trim_space(hdr), note)
            }
            new_msg[c_6] = (fix_commit_message((body as [byte])) as string)
        }
    }
    let mutable new_hash: string = ""
    last = nil
    {
        let mutable i_2 = pending.length() - 1
        while i_2 >= 0 {
            let mutable c_7 = pending[i_2]
            if ((new_msg[c_7] == "") or (new_msg[c_7] == c_7.message)) and (new_hash == "") {
                last = c_7
                i_2 -= 1
                continue
            }
            let mutable msg = new_msg[c_7]
            if msg == "" {
                msg = c_7.message
            }
            if ((last != nil) and (new_hash != "")) and not c_7.has_parent(last.hash) {
                dief("internal error: confused about pending commit graph")
            }
            let mutable git_args = ([string]) { "commit-tree", "-p" }
            for p in c_7.parents {
                if ((last != nil) and (new_hash != "")) and (p == last.hash) {
                    p = new_hash
                }
                git_args = git_args.appending(p)
            }
            git_args = git_args.appending("-m").appending(msg).appending(c_7.tree)
            os::setenv("GIT_AUTHOR_NAME", c_7.author_name)
            os::setenv("GIT_AUTHOR_EMAIL", c_7.author_email)
            os::setenv("GIT_AUTHOR_DATE", c_7.author_date)
            new_hash = trim(cmd_output("git", git_args...))
            last = c_7
            i_2 -= 1
        }
    }
    if new_hash == "" {
        return
    }
    (head_1, branch_1) = head_state()
    if head_1 != pending[0].hash {
        dief("cannot reword: commits changed underfoot\n%s", note)
    }
    if branch_1 != b.name {
        dief("cannot reword: branch changed underfoot\n%s", note)
    }
    run("git", "reset", "--soft", new_hash)
}

let reword_prolog = "Rewording multiple commit messages.\nThe # lines separate the different commits and must be left unchanged.\n"
