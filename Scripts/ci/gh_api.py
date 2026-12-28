"""GitHub REST calls for the CI scripts, with no gh CLI (it is not on every runner)."""
import json, os, time, urllib.error, urllib.parse, urllib.request


def api(url, token, accept="application/vnd.github+json", method="GET", body=None):
    """The open response to METHOD url; BODY, if given, is sent as JSON."""
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Accept": accept, "X-GitHub-Api-Version": "2022-11-28"})
    if data is not None:
        req.add_header("Content-Type", "application/json")
    # Not carried across the redirect to the storage URL, which refuses a second
    # credential.
    req.add_unredirected_header("Authorization", f"Bearer {token}")
    for wait in (2, 8, None):
        try:
            return urllib.request.urlopen(req, timeout=300)
        except urllib.error.HTTPError as e:
            # GitHub's own 5xx pass; only a read is safe to send twice
            if e.code < 500 or method != "GET" or wait is None:
                raise
            time.sleep(wait)


def call(method, path, body=None):
    """The JSON reply to METHOD on repos/$GITHUB_REPOSITORY/PATH with $GITHUB_TOKEN; None when empty."""
    url = f"https://api.github.com/repos/{os.environ['GITHUB_REPOSITORY']}/{path}"
    with api(url, os.environ["GITHUB_TOKEN"], method=method, body=body) as r:
        data = r.read()
    return json.loads(data) if data else None


def paged(path):
    """Every item of a list endpoint, 100 a page."""
    out, page, sep = [], 1, "&" if "?" in path else "?"
    while True:
        got = call("GET", f"{path}{sep}per_page=100&page={page}")
        out += got
        if len(got) < 100:
            return out
        page += 1


def jobs(run_id):
    """Every job of a workflow run (its latest attempt); GitHub answers 502 to 100 jobs of a large run."""
    out, page = [], 1
    while True:
        r = call("GET", f"actions/runs/{run_id}/jobs?per_page=30&page={page}")
        out += r["jobs"]
        if not r["jobs"] or len(out) >= r["total_count"]:
            return out
        page += 1


def q(name):
    """NAME as one path segment (a label name may hold spaces and colons)."""
    return urllib.parse.quote(name, safe="")
