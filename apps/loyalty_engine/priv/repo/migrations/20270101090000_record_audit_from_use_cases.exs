defmodule LoyaltyEngine.Infrastructure.Repo.Migrations.RecordAuditFromUseCases do
  @moduledoc """
  Lets the use cases record the audit log (D57, step 11.27).

  - A system actor, which `Audit.Actor` declares with a fixed id, may act:
    `actor_type` takes `system`, an `Ecto.Enum` value with no column change.
  - An import keeps its actor's label, the user's email or the key's name as
    it was then, so the members it enrols are recorded with it. The existing
    imports take their actor's current label.
  """

  use Ecto.Migration

  def up do
    alter table(:imports, prefix: "imports") do
      add :actor_label, :string
    end

    execute """
    UPDATE imports.imports i SET actor_label = coalesce(
      (SELECT u.email FROM identity.users u WHERE u.public_id = i.acted_by_user_id),
      (SELECT k.name FROM identity.api_keys k WHERE k.public_id = i.acted_by_api_key_id)
    )
    """

    alter table(:imports, prefix: "imports") do
      modify :actor_label, :string, null: false
    end
  end

  def down do
    alter table(:imports, prefix: "imports") do
      remove :actor_label
    end
  end
end
