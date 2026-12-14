defmodule LoyaltyEngineApi.Operator.OpenApi do
  @moduledoc "OpenAPI schemas of the operator's views of partners and members (D49)."

  defmodule Partner do
    @moduledoc "OpenAPI schema of a `partners` resource."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    OpenApiSpex.schema(
      %Schema{
        OpenApiSchema.resource("partners",
          attributes:
            OpenApiSchema.object(%{
              name: %Schema{type: :string, maxLength: 100},
              memberCount: %Schema{type: :integer, minimum: 0}
            }),
          relationships: %{programs: OpenApiSchema.to_many("programs")},
          self_link?: true
        )
        | title: "Partner",
          description: "A partner, its programs, and the number of members it enrolled"
      },
      struct?: false
    )
  end

  defmodule Operator do
    @moduledoc "OpenAPI schema of an operator, a `users` resource (D64)."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    OpenApiSpex.schema(
      %Schema{
        OpenApiSchema.resource("users",
          attributes:
            OpenApiSchema.object(%{
              email: %Schema{type: :string, format: :email},
              status: %Schema{
                type: :string,
                enum: ["invited", "active"],
                description: "`invited` until the operator first signs in"
              },
              lastSignedInAt: %Schema{type: :string, format: :"date-time", nullable: true},
              insertedAt: %Schema{type: :string, format: :"date-time"}
            })
        )
        | title: "Operator",
          description: "An operator, with their status and last sign-in"
      },
      struct?: false
    )
  end

  defmodule OperatorDocument do
    @moduledoc "OpenAPI schema of a document with one operator."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.Operator

    OpenApiSpex.schema(
      %{OpenApiSchema.object(%{data: Operator}) | title: "OperatorDocument"},
      struct?: false
    )
  end

  defmodule OperatorCollection do
    @moduledoc "OpenAPI schema of a document with the operators."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.Operator
    alias OpenApiSpex.Schema

    OpenApiSpex.schema(
      %{
        OpenApiSchema.object(%{data: %Schema{type: :array, items: Operator}})
        | title: "OperatorCollection"
      },
      struct?: false
    )
  end

  defmodule PartnerDocument do
    @moduledoc "OpenAPI schema of a document with one partner and its programs."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.Partner
    alias LoyaltyEngineApi.Programs.OpenApi.Program

    OpenApiSpex.schema(%{OpenApiSchema.document(Partner, Program) | title: "PartnerDocument"},
      struct?: false
    )
  end

  defmodule PartnerCollection do
    @moduledoc "OpenAPI schema of a document with a page of partners and their programs."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.Partner
    alias LoyaltyEngineApi.Programs.OpenApi.Program

    OpenApiSpex.schema(%{OpenApiSchema.collection(Partner, Program) | title: "PartnerCollection"},
      struct?: false
    )
  end

  defmodule Member do
    @moduledoc "OpenAPI schema of a `members` resource as the operator sees it."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    enrolment =
      OpenApiSchema.object(%{
        partnerId: %Schema{type: :string, format: :uuid},
        partnerName: %Schema{type: :string},
        customerReference: %Schema{type: :string},
        name: %Schema{type: :string}
      })

    OpenApiSpex.schema(
      %Schema{
        OpenApiSchema.resource("members",
          attributes:
            OpenApiSchema.object(%{
              email: %Schema{type: :string, format: :email},
              enrolments: %Schema{type: :array, items: enrolment}
            }),
          relationships: %{wallets: OpenApiSchema.to_many("wallets")},
          self_link?: true
        )
        | title: "OperatorMember",
          description: "A member with every enrolment, as the operator sees them"
      },
      struct?: false
    )
  end

  defmodule MemberDocument do
    @moduledoc "OpenAPI schema of a document with one member, their wallets, and accounts."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Members.OpenApi.Included
    alias LoyaltyEngineApi.Operator.OpenApi.Member

    OpenApiSpex.schema(
      %{OpenApiSchema.document(Member, Included) | title: "OperatorMemberDocument"},
      struct?: false
    )
  end

  defmodule MemberCollection do
    @moduledoc "OpenAPI schema of a document with a page of members, their wallets, and accounts."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Members.OpenApi.Included
    alias LoyaltyEngineApi.Operator.OpenApi.Member

    OpenApiSpex.schema(
      %{OpenApiSchema.collection(Member, Included) | title: "OperatorMemberCollection"},
      struct?: false
    )
  end

  defmodule Onboarding do
    @moduledoc "OpenAPI schema of the request document that onboards a partner (D51)."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    OpenApiSpex.schema(
      %Schema{
        OpenApiSchema.request("partners", %Schema{
          type: :object,
          required: [:name, :currency],
          properties: %{
            name: %Schema{type: :string, maxLength: 100, example: "Globex"},
            programName: %Schema{
              type: :string,
              maxLength: 100,
              description: "The first program's name; the partner's by default",
              example: "Globex Miles"
            },
            currency: %Schema{
              type: :string,
              pattern: "^[A-Z0-9]{2,10}$",
              description: "The first program's currency, unique on the platform",
              example: "GLOB"
            },
            userEmail: %Schema{
              type: :string,
              format: :email,
              description: "The first partner user's email, who is invited to sign in",
              example: "hank@globex.com"
            }
          }
        })
        | title: "PartnerOnboarding"
      },
      struct?: false
    )
  end

  defmodule PlatformSummary do
    @moduledoc "OpenAPI schema of the `platformSummaries` resource."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    count = %Schema{type: :integer, minimum: 0}

    program =
      OpenApiSchema.object(%{
        partnerId: %Schema{type: :string, format: :uuid},
        partnerName: %Schema{type: :string},
        name: %Schema{type: :string},
        currency: %Schema{type: :string},
        earned: count,
        redeemed: count,
        outstanding: count
      })

    resource =
      OpenApiSchema.resource("platformSummaries",
        attributes:
          OpenApiSchema.object(%{
            partnerCount: count,
            memberCount: count,
            programs: %Schema{type: :array, items: program}
          }),
        self_link?: true
      )

    OpenApiSpex.schema(
      %Schema{
        resource
        | properties: %{resource.properties | id: %Schema{type: :string, enum: ["platform"]}},
          title: "PlatformSummary",
          description:
            "The platform's partners, members, each counted once, and net points of every " <>
              "program; earned and redeemed are net of reversals"
      },
      struct?: false
    )
  end

  defmodule PlatformSummaryDocument do
    @moduledoc "OpenAPI schema of the document with the platform's summary."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.PlatformSummary

    OpenApiSpex.schema(
      %{OpenApiSchema.object(%{data: PlatformSummary}) | title: "PlatformSummaryDocument"},
      struct?: false
    )
  end

  defmodule Reconciliation do
    @moduledoc "OpenAPI schema of the `reconciliations` resource."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    discrepancy =
      OpenApiSchema.object(%{
        kind: %Schema{type: :string, enum: ["unbalanced_transaction", "balance_mismatch"]},
        subject:
          OpenApiSchema.object(%{
            type: %Schema{type: :string, enum: ["transactions", "accounts"]},
            id: %Schema{type: :string, format: :uuid, nullable: true}
          }),
        currency: %Schema{type: :string, nullable: true},
        expected: %Schema{type: :integer},
        actual: %Schema{type: :integer}
      })

    resource =
      OpenApiSchema.resource("reconciliations",
        attributes:
          OpenApiSchema.object(%{
            reconciled: %Schema{type: :boolean},
            discrepancies: %Schema{type: :array, items: discrepancy}
          }),
        self_link?: true
      )

    OpenApiSpex.schema(
      %Schema{
        resource
        | properties: %{resource.properties | id: %Schema{type: :string, enum: ["ledger"]}},
          title: "Reconciliation",
          description:
            "Whether the ledger reconciles, and each unbalanced transaction, whose entries " <>
              "sum to `actual` instead of 0, and each member account whose stored balance " <>
              "`actual` differs from the sum of its entries, `expected`"
      },
      struct?: false
    )
  end

  defmodule ReconciliationDocument do
    @moduledoc "OpenAPI schema of the document with the reconciliation of the ledger."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.Reconciliation

    OpenApiSpex.schema(
      %{OpenApiSchema.object(%{data: Reconciliation}) | title: "ReconciliationDocument"},
      struct?: false
    )
  end

  defmodule AuditEntry do
    @moduledoc "OpenAPI schema of the `auditEntries` resource."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias OpenApiSpex.Schema

    reference = fn types ->
      OpenApiSchema.object(%{
        type: %Schema{type: :string, enum: types},
        id: %Schema{type: :string, format: :uuid}
      })
    end

    actions = [
      "member_enrolled",
      "member_renamed",
      "points_earned",
      "points_redeemed",
      "transaction_reversed",
      "partner_onboarded",
      "api_key_created",
      "api_key_revoked",
      "personal_token_created",
      "personal_token_revoked",
      "user_invited",
      "webhook_endpoint_set",
      "webhook_secret_rotated",
      "webhook_event_redelivered",
      "api_key_archived",
      "operator_invited",
      "operator_revoked",
      "signed_in_with_demo_link",
      "import_created",
      "api_key_allowed_ips_set"
    ]

    actor = reference.(["users", "apiKeys", "system"])

    OpenApiSpex.schema(
      %{
        OpenApiSchema.resource("auditEntries",
          attributes:
            OpenApiSchema.object(%{
              action: %Schema{type: :string, enum: actions},
              occurredAt: %Schema{type: :string, format: :"date-time"},
              actor: %Schema{
                actor
                | properties: Map.put(actor.properties, :label, %Schema{type: :string}),
                  required: actor.required ++ [:label],
                  description:
                    "Who acted, with their email or the key's name at the time, or a system actor, by its fixed id and name, such as `seed`"
              },
              partner: %Schema{
                OpenApiSchema.object(%{
                  id: %Schema{type: :string, format: :uuid},
                  name: %Schema{type: :string, nullable: true}
                })
                | nullable: true,
                  description: "The partner acted for; null for a user of no partner"
              },
              subject:
                reference.([
                  "members",
                  "transactions",
                  "partners",
                  "apiKeys",
                  "personalTokens",
                  "users",
                  "webhookEndpoints",
                  "webhookEvents",
                  "imports"
                ]),
              details: %Schema{
                type: :object,
                additionalProperties: true,
                description:
                  "What the action changed, as it was then (D58): a movement's member, amount, currency, program, and reversedTransactionId; an enrolment's member and customerReference; a renaming's member, customerReference, previousName, and name; a key's or token's name; an onboarding's partner, program, and currency; an invited user's email; a webhook endpoint's url and enabled, a redelivered event's eventId; or an import's totalRows. Empty for entries recorded before step 7.23."
              }
            })
        )
        | title: "AuditEntry"
      },
      struct?: false
    )
  end

  defmodule AuditEntryCollection do
    @moduledoc "OpenAPI schema of a document with a page of audit entries."

    require OpenApiSpex

    alias LoyaltyEngineApi.JsonApi.OpenApiSchema
    alias LoyaltyEngineApi.Operator.OpenApi.AuditEntry

    OpenApiSpex.schema(
      %{OpenApiSchema.collection(AuditEntry) | title: "AuditEntryCollection"},
      struct?: false
    )
  end
end
