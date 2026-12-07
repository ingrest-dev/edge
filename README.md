# edge

Web server image for the [Ingrest](https://github.com/ingrest-dev) panel: nginx mainline with the Lua module stack, HTTP/3, brotli, zstd, GeoIP2 and ModSecurity on distroless Debian 13, plus the directive table the panel validates configs against.

## Contents

- Runtime on `gcr.io/distroless/cc-debian13`: no shell or package manager; binaries built with stack protector, FORTIFY, full RELRO, PIE and control-flow protection flags.
- nginx from nginx.org, verified against the signing keys in `keys/nginx.gpg`.
- Static modules: `lua-nginx-module`, `stream-lua-nginx-module`, `ngx_devel_kit`; LuaJIT 2.1.
- Dynamic modules: brotli, zstd (`GetPageSpeed/zstd-nginx-module`), GeoIP2 (HTTP), ModSecurity.
- libmodsecurity built from its release with JSON (yajl) and PCRE2 only: no XML body processor, remote rules, Lua scripts, GeoIP, LMDB or ssdeep.
- Lua libraries: `resty.core`, `resty.lrucache`, `resty.string` (`sha256`, `random`), `cjson`.
- Every source is pinned in the `Dockerfile` by version or commit and checked at build time.

## Layout

- `/usr/local/nginx/sbin/nginx`, modules in `/usr/local/nginx/modules`, Lua libraries in `/usr/local/nginx/lualib`.
- `/usr/local/nginx/directives.json`: every directive form of the build.
- Temp files, pid and lock default to `/tmp`, so the image runs with a read-only root and a tmpfs on `/tmp`.
- Licenses of nginx and every module in `/usr/local/nginx/licenses`.

## Versions

`VERSION` is `<nginx version>.<build>`; the image reports the build in `nginx -v` as `ingrest-<build>`. Every published image needs its own version: a module or package change bumps the build, and `publish` refuses a version already published with another image.

- `watch` checks the nginx mainline hourly, but GitHub drops most scheduled runs: the Cloudflare Worker in `tools/trigger` checks nginx.org every 5 minutes and dispatches `watch` when a newer signed mainline has no `nginx-<version>` branch yet. Deploy it with `CLOUDFLARE_API_TOKEN` (Workers Scripts: Edit), `CLOUDFLARE_ACCOUNT_ID` and, the first time or to rotate it, `GITHUB_TOKEN` (fine-grained, this repository, Actions: write) in `tools/trigger/deploy.sh`. A new signed release opens a pull request that bumps `VERSION`; when its CHANGES entry has security fixes, the pull request is labelled `security` and lists them.
- nginx releases are automatic: when the bot pull request builds and passes the smoke test on both architectures and changes only `VERSION`, `build` merges it, builds `main`, and `publish` signs it without review, but only when `VERSION` is the only file changed since the commit of the last published image (`commit` in `stable.json`). Anything else, modules included, waits for a merge and the `release` approval. A merge whose `VERSION` is already published (CI, docs, bot scripts) releases nothing and asks for no approval; one that changes image inputs (`Dockerfile`, `build.sh`, `patches/`, `tools/directives/`, `REFRESH`, `MIN_PANEL`, `keys/nginx.gpg`) without a new `VERSION` fails in `route`.
- `watch` also checks every module and libmodsecurity hourly (release tags; `ngx_brotli` and the GeoIP2 module by their default branch, they have no current tags) and opens one pull request for all pending moves that bumps the build in `VERSION`. `lua-nginx-module`, `stream-lua-nginx-module` and `lua-resty-core` move together, so do ModSecurity-nginx and libmodsecurity.
- While a module pull request is open, `watch` opens no other: newer moves come after it is merged or closed. A closed one is not proposed again with the same moves and build. A failed GitHub call fails the run instead of opening a partial pull request.
- To leave a module out while its move is broken, add its `ARG` name (and a reason after a space) as a line in `tools/watch/hold` on `main`; it holds the whole group it moves with.
- A module pull request lists commits that name a CVE or an advisory, or whose subject reads like a security fix (not docs, ci, style; tests, chores and merges only by id), and the repository's advisories published after the pin, unless the pinned tag is one of their patched releases and none of them is newer. Any of these labels it `security-triage`, never `security`: check them and relabel it by hand.
- Modules tracked by tags move to their default branch when it has such commits past the pin and the newest tag: these fixes can wait months for a release.
- Module, nginx and refresh pull requests all bump `VERSION`, so merging one can make another conflict (an nginx automerge then fails): resolve it by taking `VERSION` from `main` and bumping the build on top.
- `scan` also keeps one issue, "Unfixed vulnerabilities in linked libraries": HIGH or CRITICAL findings without a Debian fix in packages that nginx, its modules or libmodsecurity load. Ids checked as not affecting the image go to `tools/watch/unfixed.ignore` with the reason.
- `scan` runs Trivy on the newest published image every 6 hours: fixable HIGH or CRITICAL Debian packages open a `security` pull request that changes `REFRESH`, which makes the runtime stage reinstall and upgrade its packages, and bumps the build in `VERSION`.
- `patches/` is for emergencies only (see `patches/README.md`).

## Releases

- Every pull request builds `ghcr.io/ingrest-dev/edge:test-<version>-<commit>` for amd64 and arm64 and runs `test/smoke.sh`. Test it on a panel by pinning that tag.
- `test/smoke.sh` covers what the panel's Lua uses: every phase (init, init_worker, ssl_client_hello with `ngx.ssl.clienthello` and `ngx.ctx` passed to requests over TCP and QUIC, ssl_certificate, balancer with retries, header_filter, log, stream preread, balancer and log), timers, light threads, cosockets, shared dicts, request bodies, the bundled libraries, brotli, zstd, ModSecurity, HTTP/3 and stream SNI passthrough. Its HTTP/3 client is curl with ngtcp2 from Debian backports: the curl in Debian stable uses the OpenSSL QUIC client, which at times never sends its QPACK encoder stream, so a second request on a connection hangs.
- A merge to `main` publishes `<version>` and `<version>-<commit>`, then `publish` waits for approval in the `release` environment and adds the image digest to the signed manifest `stable.json` in the release `channels`. Signing runs one at a time in the `channel` environment, which holds `EDGE_KEY`; it refuses a build older than the newest published one and puts the previous manifest back when an upload fails.
- `publish` is the last job of `build` (`workflow_call`), not a `workflow_run` workflow: runs started with the workflow token, like the bot's build of `main`, trigger no other workflows. A newer build of `main` cancels a release still waiting for approval; a publish past that gate still finishes.
- Panels take the newest image in the manifest whose `min_panel` is not above their own version. Set `MIN_PANEL` in the pull request when an image needs a newer panel.
- Label a pull request `security` to let panels with automatic security updates install it at once.
- The manifest is signed with the minisign key in `keys/edge.pub`.

## Build

```
docker build --build-arg VERSION=$(cat VERSION) -t edge .
sh test/smoke.sh edge
```
