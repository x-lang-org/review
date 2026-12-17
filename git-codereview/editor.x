// Copyright 2015 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import io
import os
import os.exec

// editor invokes an interactive editor on a temporary file containing
// initial, blocks until the editor exits, and returns the (possibly
// edited) contents of the temporary file. It follows the conventions
// of git for selecting and invoking the editor (see git-var(1)).
function editor(mutable initial: string) -> string {
    let mutable git_editor = trim(cmd_output("git", "var", "GIT_EDITOR"))
    let (mutable temp, mutable err) = os::create_temp("", "git-codereview")
    if err != nil {
        dief("creating temp file: %v", err)
    }
    let mutable temp_name = temp.name()
    defer os::remove(temp_name)
    {
        let (_, mutable err_1) = io::write_string(temp, initial)
        if err_1 != nil {
            dief("%v", err_1)
        }
    }
    {
        let mutable err_2 = temp.close()
        if err_2 != nil {
            dief("%v", err_2)
        }
    }
    let mutable cmd = exec::command("sh", "-c", git_editor + " \"$@\"", git_editor, temp_name)
    (cmd.stdin, cmd.stdout, cmd.stderr) = (os::stdin, os::stdout, os::stderr)
    {
        let mutable err_3 = cmd.run()
        if err_3 != nil {
            os::remove(temp_name)
            dief("editor exited with: %v", err_3)
        }
    }
    let (mutable b, _tmp) = os::read_file(temp_name)
    err = _tmp
    if err != nil {
        dief("%v", err)
    }
    return (b as string)
}
