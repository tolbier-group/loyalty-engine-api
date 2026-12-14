# Development

How to build, test, check, and configure the API, and how to call it by hand.
[The local setup](SETUP_LOCAL.md) starts the API and the web client from
scratch; this guide covers the daily work on the API.

## Run and test

The project needs Erlang/OTP 29.1.2 and Elixir 1.20.5, pinned in
`.tool-versions` (`asdf install` installs them with the asdf plugins), and
Docker with Compose. From a clean checkout, run:

```bash
docker compose up -d --wait
mix setup
mix test
mix phx.server
```

Run the tests from the repository root: the domain suite creates and migrates
the test database before the API suite runs. When the API suite runs on its
own, its tests that use `ConnCase` require that database to exist.

To try the endpoints by hand, open the `.http` files in
`apps/loyalty_engine_api/requests/` with httpyac, in VS Code or from a
terminal. There is one file per use case, which creates what it needs, runs
from top to bottom, and checks each response; [the requests README](../apps/loyalty_engine_api/requests/README.md)
lists them and shows how to run them. To run them all without touching your
development database, use `mix requests`, which starts a throwaway server on
port 4100 against a throwaway database and removes both afterwards; CI runs it
on every pull request.

Every test file declares its type with `@moduletag`: `:unit`, `:integration`,
or `:http`. To run one type:

```bash
mix test --only unit
```

The server listens on `http://localhost:4000`. Its partner API reference,
generated from the code, with the webhooks and a guide to them, is at
<http://localhost:4000/api/docs>, and its OpenAPI document at `/api/openapi`
and in
[`apps/loyalty_engine_api/openapi.partner.json`](../apps/loyalty_engine_api/openapi.partner.json).
The internal reference, with every operation, is served only in development,
at <http://localhost:4000/dev/api/docs>, and its document is in
[`apps/loyalty_engine_api/openapi.json`](../apps/loyalty_engine_api/openapi.json),
which GitHub Pages publishes, read only, at
<https://tolbier.github.io/loyalty-engine-api/>.
After changing an endpoint, regenerate both files with `mix openapi.export`.
Both reference pages load Scalar at one exact version, checked with
Subresource Integrity (D63). To update it, set the new version's
`dist/browser/standalone.js` URL in
`apps/loyalty_engine_api/lib/loyalty_engine_api/api_docs/controller.ex` and
`pages/index.html`, with its hash from
`curl -sf <url> | openssl dgst -sha384 -binary | base64`; the tests fail
until both pages match.

## Quality checks

Before committing, run the single quality command, which CI also runs on every
push to `main` and every pull request:

```bash
mix quality
```

It needs PostgreSQL running and runs, in order and stopping at the first
failure:

1. `mix hex.audit`, which fails when a locked dependency was retired, since
   step 11.15, and `mix deps.audit`, which fails when one has a known
   advisory, since step 11.21. Update the dependency with
   `mix deps.update <name>`; an advisory that does not apply is ignored with
   `--ignore-advisory-ids` in the `quality` alias, with its reason.
2. Sobelow over both applications, which fails on any security finding. Fix
   it, or, after review, skip it with `# sobelow_skip ["<check>"]` above the
   function and the reason in a comment. To run it alone:
   `MIX_ENV=test mix sobelow --root apps/loyalty_engine_api --private --skip`.
3. Compilation with warnings as errors, which also reports forbidden
   dependencies between boundaries.
4. A format check that does not rewrite files. Fix formatting with `mix format`.
5. A check that the lockfile has no unused dependencies.
6. Credo in strict mode.
7. A check that `apps/loyalty_engine_api/openapi.json` and
   `openapi.partner.json` match the code.
8. Dialyzer. The first run builds its PLT in `priv/plts/` and takes several
   minutes.
9. All tests with coverage, which fails below 90% line coverage of the domain
   application. The HTML reports are written to each application's `cover/`.

`main` only accepts changes through pull requests whose `quality` check passes.
Work on a branch, open a pull request, and let it merge automatically when CI
passes:

```bash
git switch -c rm-x-y
git push -u origin rm-x-y
gh pr create --fill
gh pr merge --auto --squash
```

When the pull request's description closes an issue, such as with
`Closes #12`, the `Checks comment` workflow keeps one comment in that issue
with every job of the pull request's runs and, after the merge, of the runs on
`main`, the deploy included, each with its outcome and link. It updates the
comment whenever a run is requested or completes. To preview a comment
locally, with the GitHub CLI signed in:

```bash
REPO=tolbier/loyalty-engine-api SHA=<commit> DRY_RUN=1 \
  .github/scripts/checks-comment.sh
```

## Printable data model

`docs/data-model/` holds the printable data model, since step 11.24: the
diagram's draw.io source, `data_model.drawio`, the document,
`data_model.md`, and its A4 print, `data_model.pdf`. The print follows the
first printed data model: an introduction, the diagram's four sheets, a page
of tables per sheet, and two pages of columns and indexes per sheet. When a
migration changes a table, update the diagram in draw.io and the document,
and then regenerate the print:

```bash
bin/data-model-pdf
```

It needs `drawio`, `pandoc`, `pdfunite` and `pdfinfo` from poppler-utils,
and `google-chrome`, or `CHROME` set to another Chromium binary. It styles
the document with `print.css` and reports the pages; when a sheet outgrows
its pages, tighten its rules in `print.css`. Lint the document with
`npx --yes markdownlint-cli2 'docs/data-model/*.md'`.

Since step 11.25 the test suite keeps the document and the diagram in step
with the migrations. `DataModelDocumentTest` reads the database catalog of the
contexts' schemas after the test migrations and fails, listing each
difference, when:

- a table is missing from the document, or the document describes one the
  database lacks;
- a column's type, nullability, or key differs from the document's, or is
  missing on either side;
- a table's indexes or rules, its check constraints and triggers, differ from
  the document's;
- the diagram has no box for a table, a box for no table, or a column that
  differs in type, nullability, or the kind of its key.

The diagram writes a type without its length, such as `varchar`, and a key
only as `PK`, `UK`, `FK`, or `FK, UK`. The test does not read the print, but
`PrintsTest` checks that it was made from the current sources (see
[Prints and their sources](#prints-and-their-sources)).

## Printable use cases

`docs/use-cases/` holds the printable use cases, since step 11.26: one document
per context, `<context>_use_cases.md`: `members_use_cases.md`,
`partners_use_cases.md`, `identity_use_cases.md`, `ledger_use_cases.md`,
`webhooks_use_cases.md`, `imports_use_cases.md`, `audit_use_cases.md`, and
`health_use_cases.md`, for the `Health` capability, with its A4 print,
`<context>_use_cases.pdf`; the index, `use_cases.md`, which lists them and says
how to read them; and the print's style, `print.css`. Each document describes
the use cases of its context's facade: each with its actor, entry points, facade
functions and use case module, flows, errors, postconditions, and tables. When a
facade, a use case module, or an endpoint they cite changes, update the document
and then regenerate the prints:

```bash
bin/use-cases-pdf
```

It renders the Mermaid diagrams to SVG with `@mermaid-js/mermaid-cli`, through
`npx`, which uses the same Chrome instead of downloading one, then prints with
`pandoc` and `google-chrome`, or `CHROME` set to another Chromium binary, and
counts the pages with `pdfinfo`. Each print starts with the index's guide to
reading it, and each use case starts a new page and takes two pages at most:
check the print after a change, since no test reads its pages. A new
context's document, named after it, gets its print and its checks without any
other change. Lint the document with
`npx --yes markdownlint-cli2 'docs/use-cases/*.md'`.

`UseCasesDocumentTest` keeps the documents in step with the code. It reads
every inline code outside the diagrams and fails, listing each difference,
when:

- a module, such as `Members.UseCases.EnrolMember`, or a function, such as
  `Members.enrol/4`, does not exist; a module is written as is or without its
  `LoyaltyEngine` or `LoyaltyEngineApi` prefix;
- an endpoint, such as `GET /api/v1/members`, is not a route of the router;
- a public function of a documented facade, the context a document's name
  gives, is on no use case's `**Facade:**` item, by its widest arity, nor on
  a `**Not a use case:**` item;
- a module of the context's `UseCases` namespace is on no use case's
  `**Module:**` item, nor, as a helper of the use cases, on a
  `**Not a use case:**` item;
- a callback of the context's ports is on no use case's `**Ports:**` item,
  nor, when only a process outside the use cases calls it, such as the
  imports pipeline's producer, on a `**Not a use case:**` item;
- a use case's module, or a helper it names, does not call a port callback
  that its `**Ports:**` item lists. A port that two contexts name alike is
  written with its context, such as `Ledger.Ports.MemberLookup`;
- an error code a use case cites, the atom of an inline `{:error, :code}` or
  an inline code with an underscore on its alternative flows and errors, is
  neither in the types or specs of its modules and facade functions, or of
  the modules their types name, nor a literal of their source or of the API's,
  such as `"client_generated_id"`, nor a field's error, `<field>_<error>`,
  such as an import row's `email_invalid_format`;
- an audit action a use case cites, an inline code with an underscore within
  three words after `record`, `records`, or `recorded`, is not an action of
  `Audit.Entry`, or its module records an action, through
  `Audit.record_with/4`, that it does not cite.

## Prints and their sources

Since step 11.38 each folder of prints keeps a `prints.json`, which its
script writes after printing: `docs/use-cases/prints.json`,
`docs/data-model/prints.json`, and, since step 11.39,
`docs/architecture/prints.json`. For each print it lists its sources, the
documents, the index, the diagram, and the style it is made from, the pinned
tools that change it, such as mermaid-cli, and the SHA-256 fingerprint of
both, which `bin/lib/prints.py` computes. `PrintsTest` computes the same
fingerprint from the files and fails, naming the script to run, when a
source changed after its print, when a document of the folder has no print,
or when a print or a source is missing. It needs none of the printing tools,
so it runs in CI. When a test of a document fails, update the document, then
run its script, `bin/use-cases-pdf`, `bin/data-model-pdf`, or
`bin/architecture-poster`, and commit the prints with their `prints.json`.

A print made again from the same sources is not the same file: Chrome
writes the time of the print into it, and its bytes vary slightly. Commit a
print only when its text or its pages changed, and `prints.json` in any case.

## Architecture poster

`docs/architecture/` holds the poster of the whole application, since step
11.39 (D75): `poster.dot`, its Graphviz graph, `poster.svg`, the graph laid
out, and `poster.pdf`, its print on 16 A4 portrait pages to lay out 4 by 4,
columns A to D from left to right and rows 1 to 4 from top to bottom. Each
page keeps a 10 mm margin, shows 4 mm of its neighbours past its inner
edges, and marks its part's corners: trim along the marks and butt the
pages together.

`LoyaltyEngineApi.ArchitectureGraph`, in the API's test support, builds the
graph from the router, the applications' supervision trees, the use cases
documents, and the references in the modules' sources.
`ArchitectureGraphTest` fails when `poster.dot` is not the graph the code
gives, and `PrintsTest` when the PDF or the SVG is older than `poster.dot`.
After a change to a route, a supervised process, a use case, a port, an
adapter, or a schema, regenerate the poster:

```bash
bin/architecture-poster
```

It writes `poster.dot` through `mix run` in the test environment, lays it
out with Graphviz's `dot`, prints the pages with `google-chrome`, or
`CHROME` set to another Chromium binary, and counts them with `pdfinfo`. It
fails when the poster's smallest text would print under 7 pt: then give the
graph less detail. Graphviz is a package of most systems, such as
`sudo apt install graphviz`.

## Configuration

The local defaults need no setup. A variable replaces its default only when it
is set:

| Variable | Used by | Default |
| --- | --- | --- |
| `PGHOST` | Development and test | `localhost` |
| `PGPORT` | Development, test, and Docker Compose | `5432` |
| `PGUSER` | Development, test, and Docker Compose | `postgres` |
| `PGPASSWORD` | Development, test, and Docker Compose | `postgres` |
| `PORT` | API | `4000` |
| `HEALTH_CHECK_TIMEOUT_MS` | Health check time limit | `2000` |
| `CORS_ALLOWED_ORIGINS` | Browser origins allowed by CORS, comma-separated | None |
| `PAGE_DEFAULT_SIZE` | Items per page of a collection when not requested | `20` |
| `PAGE_MAX_SIZE` | Largest page size a client can request | `100` |
| `SIGN_IN_URL` | Web client page that receives sign-in links | `http://localhost:5173/sign-in` |
| `MAIL_FROM` | Address that sends the sign-in emails | `sign-in@localhost` |
| `DEMO_LINKS_ENABLED` | Whether the operators' permanent demo links sign in, with `true` or `1` (D65) | Off; on in tests |
| `CLIENT_IP_HEADER` | Header with the client's address behind a proxy; empty for the peer | None; `fly-client-ip` in production |

The validities of links and sessions, the sign-in rate limits, the import
limits and pipeline, and the webhook queue are also set by variables, listed
in [the configuration](CONFIGURATION.md) (D70).

To change them, copy `.envrc.example` to `.envrc`, which Git ignores, and load it
with `source .envrc` in each terminal, or with `direnv` if you use it. Docker
Compose only sees the variables of the shell that runs it. Production requires
`DATABASE_URL`, `SECRET_KEY_BASE`, `SIGN_IN_URL`, `RESEND_API_KEY`, and
`WEBHOOK_ENCRYPTION_KEY`, the key that encrypts the webhook secrets,
connects to the database with TLS, and
reads `POOL_SIZE` (`10` when unset) and `PHX_HOST`, the public host of
generated URLs. [The deployment](DEPLOYMENT.md) describes the Fly.io
demo.
An invalid port, pool size, health check time limit, page size, CORS origin,
client address header, or tuning setting stops startup. Tests ignore
`HEALTH_CHECK_TIMEOUT_MS`, `PAGE_DEFAULT_SIZE`, `PAGE_MAX_SIZE`,
`CORS_ALLOWED_ORIGINS`, `CLIENT_IP_HEADER`, and the tuning settings, and use
fixed values, so your `.envrc` does not change their results.

PostgreSQL is published only on `127.0.0.1`.

> [!WARNING]
> PostgreSQL sets `PGUSER` and `PGPASSWORD` only when it initializes an empty
> volume. Changing them later does not change the credentials of an existing
> `postgres_data` volume. Change them inside PostgreSQL, or remove the volume
> with `docker compose down -v`, which deletes all its local data.

## Try the API by hand

Check that the API can query PostgreSQL:

```bash
curl -i http://localhost:4000/api/health
```

It returns `200` with `{"meta":{"status":"ok"}}`, or `503` with a
`service_unavailable` error when the database is unavailable.

Sign in with a magic link. Create a user, ask for a link, and open the email in
the local mailbox at <http://localhost:4000/dev/mailbox>; the web client's
sign-in page exchanges its token for the session cookie:

```bash
mix loyalty_engine.create_user ada@example.com --operator
mix loyalty_engine.create_partner Acme --currency ACME --user grace@acme.com
curl -i http://localhost:4000/api/v1/sign-in-links \
  -H 'Content-Type: application/vnd.api+json' \
  -d '{"data":{"type":"signInLinks","attributes":{"email":"ada@example.com"}}}'
```

A partner user lists the partner's users with `GET /api/v1/users` and invites
a colleague with `POST /api/v1/users`, who is emailed a link to sign in
(D59).

A partner user creates an API key with `POST /api/v1/api-keys`, and the
partner's systems send it to enrol a customer, which emails them a notice, and
read their wallets:

```bash
KEY=le_live_...
curl -i http://localhost:4000/api/v1/members \
  -H "Authorization: Bearer $KEY" \
  -H 'Content-Type: application/vnd.api+json' \
  -d '{"data":{"type":"members","attributes":{"customerReference":"C-1","name":"Ada","email":"ada@example.com"}}}'
curl -i http://localhost:4000/api/v1/members -H "Authorization: Bearer $KEY"
curl -i http://localhost:4000/api/v1/members/<id>/wallets -H "Authorization: Bearer $KEY"
```

A partner user sets the partner's webhook endpoint with `PUT
/api/v1/webhook-endpoint`, whose answer shows its `whsec_` secret once, and
the partner's systems see each event's attempts and redeliver a failed one:

```bash
curl -i http://localhost:4000/api/v1/webhook-events -H "Authorization: Bearer $KEY"
curl -i -X POST http://localhost:4000/api/v1/webhook-events/evt_.../redelivery \
  -H "Authorization: Bearer $KEY"
```

They also upload a file of customers and operations, one JSON object per line,
whose customers are enrolled, or renamed, and then whose operations are applied,
in the background:

```bash
curl -i http://localhost:4000/api/v1/imports -H "Authorization: Bearer $KEY" \
  -H 'Content-Type: application/jsonl' --data-binary @operations.jsonl
```

They then follow the import, whose end sends an `import.completed` webhook, and
see which of its rows failed:

```bash
curl -i http://localhost:4000/api/v1/imports -H "Authorization: Bearer $KEY"
curl -i http://localhost:4000/api/v1/imports/... -H "Authorization: Bearer $KEY"
curl -ig 'http://localhost:4000/api/v1/imports/.../rows?filter[status]=failed' \
  -H "Authorization: Bearer $KEY"
```

The files in `apps/loyalty_engine_api/requests/` have a request for every
scenario of each use case, including errors.
