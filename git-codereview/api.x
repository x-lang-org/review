// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import encoding.json
import fmt
import io
import net.http
import net.url
import os
import os.user
import path.filepath
import runtime
import sort
import strings
import sync

// auth holds cached data about authentication to Gerrit.
let mutable auth: struct { initialized: boolean, host: string, url: string, project: string, cookie_name: string, cookie_value: string, user: string, password: string }

// loadGerritOriginMutex is used to control access when initializing auth
// in loadGerritOrigin, which can be called in parallel by "pending".
// We use a mutex rather than a sync.Once because the tests clear auth.
let mutable load_gerrit_origin_mutex: sync::Mutex

// loadGerritOrigin loads the Gerrit host name from the origin remote.
// This sets auth.{initialized,host,url,project}.
// If the origin remote does not appear to be a Gerrit server
// (is missing, is GitHub, is not https, has too many path elements),
// loadGerritOrigin dies.
function load_gerrit_origin() {
    load_gerrit_origin_mutex.lock()
    defer load_gerrit_origin_mutex.unlock()
    if auth.initialized {
        return
    }
    let mutable origin = config()["gerrit"]
    let mutable origin_url = trim(cmd_output("git", "config", "remote.origin.url"))
    let mutable err = load_gerrit_origin_internal(origin, origin_url)
    if err != nil {
        dief("failed to load Gerrit origin: %v", err)
    }
    auth.initialized = true
}

// loadGerritOriginInternal does the work of loadGerritOrigin, just extracted out
// for easier testing.
function load_gerrit_origin_internal(mutable origin: string, mutable remote_origin: string) -> Error {
    let (mutable origin_url, mutable err) = url::parse(remote_origin)
    if err != nil {
        return fmt::errorf("failed to parse git's remote.origin.url %q as a URL: %v", remote_origin, err)
    } else {
        origin_url.user = nil
        remote_origin = origin_url.string()
    }
    let mutable has_gerrit_config = true
    if origin == "" {
        has_gerrit_config = false
        origin = remote_origin
    }
    if strings::contains(origin, "github.com") {
        return fmt::errorf("git origin must be a Gerrit host, not GitHub: %s", origin)
    }
    if strings::has_prefix(origin, "sso://go/") or strings::has_prefix(origin, "rpc://go/") {
        origin = "https://go.googlesource.com/" + origin["sso://go/".length()..]
    }
    {
        let mutable googlesource_index = strings::index(origin, ".googlesource.com")
        if googlesource_index >= 0 {
            if not strings::has_prefix(origin, "https://") {
                return fmt::errorf("git origin must be an https:// URL: %s", origin)
            }
            origin = strings::trim_right(origin, "/")
            if strings::count(origin, "/") != 3 {
                return fmt::errorf("git origin is malformed: %s", origin)
            }
            let mutable host = origin["https://".length()..<strings::last_index(origin, "/")]
            let mutable url_1 = origin
            let mutable i = googlesource_index
            url_1 = (url_1[..<i] + "-review") + url_1[i..]
            i = strings::last_index(url_1, "/")
            let (_tmp, mutable project) = (url_1[..<i], url_1[i + 1..])
            url_1 = _tmp
            auth.host = host
            auth.url = url_1
            auth.project = project
            return nil
        }
    }
    auth.host = origin_url.host
    if has_gerrit_config {
        if not strings::has_prefix(remote_origin, origin) {
            return fmt::errorf("Gerrit origin %q from %q different than git origin url %q", origin, config_path, origin_url)
        }
        auth.project = strings::trim(strings::trim_prefix(remote_origin, origin), "/")
        auth.url = origin
    } else {
        auth.project = strings::trim(origin_url.path, "/")
        auth.url = strings::trim_suffix(remote_origin, origin_url.path)
    }
    return nil
}

// testHomeDir is empty for normal use. During tests it may be set and used
// in place of the actual home directory. Tests may still need to
// set the HOME var for sub-processes such as git.
let mutable test_home_dir = ""

function netrc_name() -> string {
    if runtime::GOOS == "windows" {
        return "_netrc"
    }
    return ".netrc"
}

// loadAuth loads the authentication tokens for making API calls to
// the Gerrit origin host.
function load_auth() {
    if (auth.user != "") or (auth.cookie_name != "") {
        return
    }
    load_gerrit_origin()
    {
        let (mutable cookie_file, _) = trim_err(cmd_output_err("git", "config", "--path", "--get-urlmatch", "http.cookiefile", auth.url))
        if cookie_file != "" {
            let (mutable data, _) = os::read_file(cookie_file)
            let mutable max_match = -1
            for line in lines((data as string)) {
                let mutable f = strings::split(line, "\t")
                if (f.length() >= 7) and ((f[0] == auth.host) or (strings::has_prefix(f[0], ".") and strings::has_suffix(auth.host, f[0]))) {
                    if f[0].length() > max_match {
                        auth.cookie_name = f[5]
                        auth.cookie_value = f[6]
                        max_match = f[0].length()
                    }
                }
            }
            if max_match > 0 {
                return
            }
        }
    }
    let mutable netrc = netrc_name()
    let mutable home_dir = test_home_dir
    if home_dir == "" {
        let (mutable usr, mutable err) = user::current()
        if err != nil {
            dief("failed to get current user home directory to look for %q: %v", netrc, err)
        }
        home_dir = usr.home_dir
    }
    let (mutable data_1, _) = os::read_file(filepath::join(home_dir, netrc))
    for line_1 in lines((data_1 as string)) {
        {
            let mutable i = strings::index(line_1, "#")
            if i >= 0 {
                line_1 = line_1[..<i]
            }
        }
        let mutable f_1 = strings::fields(line_1)
        if ((((f_1.length() >= 6) and (f_1[0] == "machine")) and (f_1[1] == auth.host)) and (f_1[2] == "login")) and (f_1[4] == "password") {
            auth.user = f_1[3]
            auth.password = f_1[5]
            return
        }
    }
    dief("cannot find authentication info for %s", auth.host)
}

// gerritError is an HTTP error response served by Gerrit.
struct GerritError {
    url: string,
    status_code: integer,
    status: string,
    body: string,
}

export function (mutable e: &GerritError).error() -> string {
    if e.status_code == http::STATUS_NOT_FOUND {
        return "change not found on Gerrit server"
    }
    let mutable extra = strings::trim_space(e.body)
    if extra != "" {
        extra = ": " + extra
    }
    return fmt::sprintf("%s%s", e.status, extra)
}

// gerritAPI executes a GET or POST request to a Gerrit API endpoint.
// It uses GET when requestBody is nil, otherwise POST. If target != nil,
// gerritAPI expects to get a 200 response with a body consisting of an
// anti-xss line (]})' or some such) followed by JSON.
// If requestBody != nil, gerritAPI sets the Content-Type to application/json.
function gerrit_api(mutable path: string, mutable request_body: [byte], mutable target: any) -> Error {
    let mutable err: Error = nil
    let mutable resp_body_bytes: [byte] = nil
    defer function() {
        if err != nil {
            fmt::fprintf(os::stderr, "git-codereview: fetch %s: %v\n", path, err)
            if resp_body_bytes.length() > 0 {
                fmt::fprintf(os::stderr, "Gerrit response:\n%s\n", resp_body_bytes)
            }
        }
    }()
    load_auth()
    if not strings::has_prefix(path, "/") {
        dief("internal error: gerritAPI called with malformed path")
    }
    let mutable url_1 = auth.url + path
    let mutable method = "GET"
    let mutable reader: io::Reader = nil
    if request_body != nil {
        method = "POST"
        reader = bytes::new_reader(request_body)
    }
    let (mutable req, _tmp) = http::new_request(method, url_1, reader)
    err = _tmp
    if err != nil {
        err = err
        return err
    }
    if request_body != nil {
        req.header.set("Content-Type", "application/json")
    }
    if auth.cookie_name != "" {
        req.add_cookie(&http::Cookie { name: auth.cookie_name, value: auth.cookie_value })
    } else {
        req.set_basic_auth(auth.user, auth.password)
    }
    let (mutable resp, _tmp_1) = http::default_client.do(req)
    err = _tmp_1
    if err != nil {
        err = err
        return err
    }
    let (mutable body, _tmp_2) = io::read_all(resp.body)
    err = _tmp_2
    resp.body.close()
    resp_body_bytes = body
    if err != nil {
        err = fmt::errorf("reading response body: %v", err)
        return err
    }
    if resp.status_code != http::STATUS_OK {
        err = &GerritError { url: url_1, status_code: resp.status_code, status: resp.status, body: (body as string) }
        return err
    }
    if target != nil {
        let mutable i = bytes::index_byte(body, '\n')
        if i < 0 {
            err = fmt::errorf("%s: malformed json response - bad header", url_1)
            return err
        }
        body = body[i..]
        {
            let mutable err_1 = json::unmarshal(body, target)
            if err_1 != nil {
                err = fmt::errorf("%s: malformed json response", url_1)
                return err
            }
        }
    }
    err = nil
    return err
}

// fullChangeID returns the unambiguous Gerrit change ID for the commit c on branch b.
// The returned ID has the form project~originbranch~Ihexhexhexhexhex.
// See https://gerrit-review.googlesource.com/Documentation/rest-api-changes.html#change-id for details.
function full_change_id(mutable b: &Branch, mutable c: &Commit) -> string {
    load_gerrit_origin()
    return (((auth.project + "~") + strings::trim_prefix(b.origin_branch(), "origin/")) + "~") + c.change_id
}

// readGerritChange reads the metadata about a change from the Gerrit server.
// The changeID should use the syntax project~originbranch~Ihexhexhexhexhex returned
// by fullChangeID. Using only Ihexhexhexhexhex will work provided it uniquely identifies
// a single change on the server.
// The changeID can have additional query parameters appended to it, as in "normalid?o=LABELS".
// See https://gerrit-review.googlesource.com/Documentation/rest-api-changes.html#change-id for details.
function read_gerrit_change(mutable change_id: string) -> (&GerritChange, Error) {
    let mutable c: GerritChange = GerritChange {}
    let mutable err = gerrit_api("/a/changes/" + change_id, nil, &c)
    if err != nil {
        return (nil, err)
    }
    return (&c, nil)
}

// readGerritChanges is like readGerritChange but expects changeID
// to be a query parameter list like q=change:XXX&q=change:YYY&o=OPTIONS,
// and it expects to receive a JSON array of GerritChanges, not just one.
function read_gerrit_changes(mutable query: string) -> ([[&GerritChange]], Error) {
    let (mutable v, mutable err) = url::parse_query(query)
    if err != nil {
        return (nil, err)
    }
    let mutable results: [Channel<GerritChangeResult>] = nil
    while v["q"].length() > 0 {
        let mutable n = v["q"].length()
        if n > 10 {
            n = 10
        }
        let mutable all = v["q"]
        v["q"] = all[..<n]
        let mutable query_1 = v.encode()
        v["q"] = all[n..]
        let mutable ch = Channel<GerritChangeResult>::new(1)
        concurrently { read_gerrit_changes_batch(query_1, n, ch) }
        results = results.appending(ch)
    }
    let mutable c: [[&GerritChange]] = nil
    for ch_1 in results {
        let mutable res = ch_1.receive()
        if res.err != nil {
            return (nil, res.err)
        }
        c = c.extend(res.c)
    }
    return (c, nil)
}

struct GerritChangeResult {
    c: [[&GerritChange]],
    err: Error,
}

function read_gerrit_changes_batch(mutable query: string, mutable n: integer, mutable ch: Channel<GerritChangeResult>) {
    let mutable c: [[&GerritChange]] = nil
    let mutable arg: any = &c
    if n == 1 {
        c = c.appending(nil)
        arg = &c[0]
    }
    let mutable err = gerrit_api("/a/changes/?" + query, nil, arg)
    if (c.length() != n) and (err == nil) {
        err = fmt::errorf("gerrit result count mismatch")
    }
    ch.send(GerritChangeResult { c: c, err: err })
}

// GerritChange is the JSON struct for a Gerrit ChangeInfo, returned by a Gerrit CL query.
export struct GerritChange {
    export id: string,
    export project: string,
    export branch: string,
    export change_id: string `json:"change_id"`,
    export subject: string,
    export status: string,
    export created: string,
    export updated: string,
    export insertions: integer,
    export deletions: integer,
    export number: integer `json:"_number"`,
    export owner: &GerritAccount,
    export labels: {string: &GerritLabel},
    export current_revision: string `json:"current_revision"`,
    export revisions: {string: &GerritRevision},
    export messages: [&GerritMessage],
    export total_comment_count: integer `json:"total_comment_count"`,
    export unresolved_comment_count: integer `json:"unresolved_comment_count"`,
}

// LabelNames returns the label names for the change, in lexicographic order.
export function (mutable g: &GerritChange).label_names() -> [string] {
    let mutable names: [string] = nil
    for name in g.labels.keys() {
        names = names.appending(name)
    }
    sort::strings(names)
    return names
}

// GerritMessage is the JSON struct for a Gerrit MessageInfo.
export struct GerritMessage {
    export author: struct { export name: string },
    export message: string,
}

// GerritLabel is the JSON struct for a Gerrit LabelInfo.
export struct GerritLabel {
    export optional: boolean,
    export blocking: boolean,
    export approved: &GerritAccount,
    export rejected: &GerritAccount,
    export all: [&GerritApproval],
}

// GerritAccount is the JSON struct for a Gerrit AccountInfo.
export struct GerritAccount {
    export id: integer `json:"_account_id"`,
    export name: string,
    export email: string,
    export username: string,
}

// GerritApproval is the JSON struct for a Gerrit ApprovalInfo.
export struct GerritApproval {
    export GerritAccount,
    export value: integer,
    export date: string,
}

// GerritRevision is the JSON struct for a Gerrit RevisionInfo.
export struct GerritRevision {
    export number: integer `json:"_number"`,
    export ref: string,
    export fetch: {string: &GerritFetch},
}

// GerritFetch is the JSON struct for a Gerrit FetchInfo.
export struct GerritFetch {
    export url: string,
    export ref: string,
}

// GerritComment is the JSON struct for a Gerrit CommentInfo.
export struct GerritComment {
    export patch_set: string `json:"patch_set"`,
    export id: string,
    export path: string,
    export side: string,
    export parent: string,
    export line: string,
    export range: &GerritCommentRange,
    export in_reply_to: string,
    export message: string,
    export updated: string,
    export author: &GerritAccount,
    export tag: string,
    export unresolved: boolean,
    export change_message_id: string `json:"change_message_id"`,
    export commit_id: string `json:"commit_id"`,
}

// GerritCommentRange is the JSON struct for a Gerrit CommentRange.
export struct GerritCommentRange {
    export start_line: integer `json:"start_line"`,
    export start_character: integer `json:"start_character"`,
    export end_line: integer `json:"end_line"`,
    export end_character: integer `json:"end_character"`,
}

// GerritContextLine is the JSON struct for a Gerrit ContextLine.
export struct GerritContextLine {
    export line_number: integer `json:"line_number"`,
    export context_line: string `json:"context_line"`,
}

// GerritCommentInput is the JSON struct for a Gerrit CommentInput.
export struct GerritCommentInput {
    export id: string `json:"id,omitempty"`,
    export path: string `json:"path,omitempty"`,
    export side: string `json:"side,omitempty"`,
    export line: integer `json:"line,omitempty"`,
    export range: &GerritCommentRange `json:"range,omitempty"`,
    export in_reply_to: string `json:"in_reply_to,omitempty"`,
    export message: string `json:"message,omitempty"`,
    export unresolved: &boolean `json:"unresolved,omitempty"`,
}
