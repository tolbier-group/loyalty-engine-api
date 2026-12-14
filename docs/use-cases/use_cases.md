# Use cases by context

The printable use cases of each context: what its facade offers its clients,
who calls it and through which endpoint or context, what each use case checks,
changes, and answers. Each context has its own document,
`<context>_use_cases.md`, and its A4 print, `<context>_use_cases.pdf`, which
starts with this page's guide to reading it. They describe every context,
`Members`, `Partners`, `Identity`, `Ledger`, `Webhooks`, `Imports`, and
`Audit`, and the operational capability `Health`.

[The domain's use cases](../USE_CASES.md) follow the business across
contexts, in the roadmap's order; these documents follow the code, context by
context. [The printable data model](../data-model/data_model.md) describes the
tables each use case touches.

| Context | Document | Print |
| --- | --- | --- |
| `Members` | [Members use cases](members_use_cases.md) | [`members_use_cases.pdf`](members_use_cases.pdf) |
| `Partners` | [Partners use cases](partners_use_cases.md) | [`partners_use_cases.pdf`](partners_use_cases.pdf) |
| `Identity` | [Identity use cases](identity_use_cases.md) | [`identity_use_cases.pdf`](identity_use_cases.pdf) |
| `Ledger` | [Ledger use cases](ledger_use_cases.md) | [`ledger_use_cases.pdf`](ledger_use_cases.pdf) |
| `Webhooks` | [Webhooks use cases](webhooks_use_cases.md) | [`webhooks_use_cases.pdf`](webhooks_use_cases.pdf) |
| `Imports` | [Imports use cases](imports_use_cases.md) | [`imports_use_cases.pdf`](imports_use_cases.pdf) |
| `Audit` | [Audit use cases](audit_use_cases.md) | [`audit_use_cases.pdf`](audit_use_cases.pdf) |
| `Health` | [Health use cases](health_use_cases.md) | [`health_use_cases.pdf`](health_use_cases.pdf) |

## How to read it

Each context's document opens with a diagram of its actors and use cases and
a summary table. Each use case then has:

- **Actor**: who starts it. Besides people's roles, partner, operator, and
  member, an actor can be another context, through its facade, or a system
  actor of a job or task, such as the seed.
- **Entry points**: the HTTP endpoints and the modules of other contexts that
  call it.
- **Facade** and **Module**: the facade's functions and the use case module
  behind them, under `LoyaltyEngine`.
- **Ports**: the context's ports that the use case calls, each with the
  adapter functions that implement the callbacks it calls, or none when it
  goes only through other use cases and facades.
- **Trigger**, **Input**, and **Output**: what starts it, what it takes, with
  its rules, and what it gives back, from the facade and from the API.
- **Preconditions**, then a sequence diagram of its main flow, from the actor
  to the database.
- **Main flow**, **Alternative flows and errors**, and
  **Postconditions**.
- **Example**: a request or an answer of the context's endpoints.
- **Tables** and **Other contexts**: what it reads or writes, and what it asks
  of or gives other contexts.

Each use case is one use case module of the context, with every facade function
that module serves; its print starts a new page and takes two pages at most. A
facade function that serves no use case, such as a constant, and a module of the
use cases that only helps them are on a **Not a use case** item of the context,
with the reason. The comments are of two kinds, as in the data model:

- **Review**: something that may cause problems and deserves a decision.
- **Note**: a limitation or a detail worth knowing.

The test suite checks that every module, function, and endpoint in code in a
context's document exists, that every public function of each documented facade
belongs to a use case, that every use case module is exactly one use case, and
that each use case's module calls the port callbacks it lists, each implemented
by its adapter, with every callback of the context's ports in a use case and in
its table.
