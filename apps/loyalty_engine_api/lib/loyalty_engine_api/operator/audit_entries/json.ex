defmodule LoyaltyEngineApi.Operator.AuditEntries.JSON do
  @moduledoc """
  Renders the audit log (D57) as JSON:API `auditEntries` resources: the
  action, when it occurred, the actor, a user or an API key with its email or
  name then, or a system actor, by its fixed id and name, such as `seed`, the
  partner with its name, or `null`, the subject, and the
  details of what it changed, as they were then (D58).
  """

  use LoyaltyEngineApi, :verified_routes

  alias LoyaltyEngineApi.JsonApi.Pagination

  @typedoc "The entry fields that are rendered; other fields are ignored."
  @type entry :: %{
          :public_id => String.t(),
          :action => atom(),
          :actor_type => :user | :api_key | :system,
          :actor_id => String.t(),
          :actor_label => String.t(),
          :partner_id => String.t() | nil,
          :subject_type => atom(),
          :subject_id => String.t(),
          :details => map(),
          :inserted_at => DateTime.t(),
          optional(atom()) => term()
        }

  @doc """
  A document with a page of entries and pagination links that keep the
  filter, naming each entry's partner from `partner_names`.
  """
  @spec index(
          %{entries: [entry()], total: non_neg_integer(), page: Pagination.page()},
          %{String.t() => String.t()},
          %{atom() => String.t()}
        ) :: map()
  def index(%{entries: entries, total: total, page: page}, partner_names, filter) do
    %{
      data: Enum.map(entries, &resource(&1, partner_names)),
      links: Pagination.links(~p"/api/v1/operator/audit-entries", page, total, filter),
      meta: Pagination.meta(total)
    }
  end

  defp resource(entry, partner_names) do
    %{
      type: "auditEntries",
      id: entry.public_id,
      attributes: %{
        action: Atom.to_string(entry.action),
        occurredAt: entry.inserted_at,
        actor: %{
          type: resource_type(entry.actor_type),
          id: entry.actor_id,
          label: entry.actor_label
        },
        partner: partner(entry.partner_id, partner_names),
        subject: %{type: resource_type(entry.subject_type), id: entry.subject_id},
        details: camelize(entry.details)
      }
    }
  end

  # Details are stored with snake_case keys and rendered in camelCase (D17).
  defp camelize(%{} = map),
    do: Map.new(map, fn {key, value} -> {key |> to_string() |> camel_case(), camelize(value)} end)

  defp camelize(value), do: value

  defp camel_case(key) do
    [first | rest] = String.split(key, "_")
    Enum.join([first | Enum.map(rest, &String.capitalize/1)])
  end

  defp partner(nil, _names), do: nil
  defp partner(id, names), do: %{id: id, name: Map.get(names, id)}

  defp resource_type(:system), do: "system"
  defp resource_type(:user), do: "users"
  defp resource_type(:api_key), do: "apiKeys"
  defp resource_type(:member), do: "members"
  defp resource_type(:transaction), do: "transactions"
  defp resource_type(:partner), do: "partners"
  defp resource_type(:personal_token), do: "personalTokens"
  defp resource_type(:webhook_endpoint), do: "webhookEndpoints"
  defp resource_type(:webhook_event), do: "webhookEvents"
  defp resource_type(:import), do: "imports"
end
