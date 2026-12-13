defmodule LoyaltyEngine.Infrastructure.SchemasTest do
  # Each table lives in the PostgreSQL schema of its context, without a prefix
  # that repeats it; Oban's tables live in oban, and only Ecto's record of the
  # migrations stays in public (D69).
  use LoyaltyEngine.DataCase, async: true

  @moduletag :integration

  alias LoyaltyEngine.Infrastructure.Repo

  @tables %{
    "audit" => ["entries"],
    "identity" => ["api_keys", "user_members", "users", "users_tokens"],
    "imports" => ["imports", "rows"],
    "ledger" => ["accounts", "entries", "programs", "reversal_reasons", "transactions", "wallets"],
    "members" => ["enrolments", "members"],
    "partners" => ["partners"],
    "oban" => ["oban_jobs", "oban_peers"],
    "public" => ["schema_migrations"],
    "webhooks" => ["attempts", "endpoints", "events"]
  }

  test "[BE_11_10] keeps each table in its context's schema" do
    %{rows: rows} =
      Repo.query!(
        "SELECT table_schema, table_name FROM information_schema.tables " <>
          "WHERE table_type = 'BASE TABLE' " <>
          "AND table_schema NOT IN ('pg_catalog', 'information_schema') " <>
          "ORDER BY table_schema, table_name"
      )

    assert Enum.group_by(rows, &hd/1, &List.last/1) == @tables
  end

  test "[BE_11_10] keeps the trigger functions in the schemas of their tables" do
    %{rows: rows} =
      Repo.query!(
        "SELECT n.nspname, p.proname FROM pg_proc p " <>
          "JOIN pg_namespace n ON n.oid = p.pronamespace " <>
          "WHERE n.nspname IN ('public', 'ledger', 'audit', 'webhooks') AND p.prolang = " <>
          "(SELECT oid FROM pg_language WHERE lanname = 'plpgsql') ORDER BY 1, 2"
      )

    assert rows == [
             ["audit", "reject_change"],
             ["ledger", "assert_balanced"],
             ["ledger", "check_entry_balanced"],
             ["ledger", "check_transaction_balanced"],
             ["ledger", "note_new_transaction"],
             ["ledger", "reject_change"],
             ["ledger", "reject_entry_of_committed_transaction"],
             ["webhooks", "reject_attempt_change"]
           ]
  end
end
