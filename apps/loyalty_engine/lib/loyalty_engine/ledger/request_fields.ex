defmodule LoyaltyEngine.Ledger.RequestFields do
  @moduledoc """
  Validation shared by the ledger's requests, `MovementRequest` and
  `ReversalRequest`: error codes per field, public ids compared in lowercase,
  and the encoding of a request fingerprint (D28, D30).
  """

  alias LoyaltyEngine.Audit.Actor

  @typedoc """
  Who acts (D52): a user or an API key, or the system or `nil` for the
  platform's own tasks, which a request records as no one.
  """
  @type actor :: Actor.t() | nil

  @typedoc "Why a field is invalid."
  @type error_code :: :required | :invalid_format | :not_positive | :too_large | :too_long

  @doc "Returns the first error code of each invalid field of a changeset."
  @spec error_codes(Ecto.Changeset.t()) :: %{optional(atom()) => error_code()}
  def error_codes(%Ecto.Changeset{errors: errors}) do
    errors
    |> Enum.reverse()
    |> Map.new(fn {field, {_message, opts}} ->
      {field, error_code(opts[:validation], opts[:kind])}
    end)
  end

  defp error_code(:required, _kind), do: :required
  defp error_code(:number, :less_than_or_equal_to), do: :too_large
  defp error_code(:number, _kind), do: :not_positive
  defp error_code(:length, _kind), do: :too_long
  defp error_code(validation, _kind) when validation in [:format, :cast], do: :invalid_format

  @doc """
  Turns the result of a request's validation into the result of its use case:
  validation errors become `{:invalid, errors}`, and a valid request whose id
  field is not a UUID gets `not_found`, because no entity can have that id.
  Field errors take precedence over a malformed id.
  """
  @spec parse({:ok, request}, atom(), not_found) :: {:ok, request} | {:error, not_found}
        when request: map(), not_found: atom()
  @spec parse({:error, errors}, atom(), atom()) :: {:error, {:invalid, errors}}
        when errors: %{optional(atom()) => error_code()}
  def parse({:error, errors}, _id_field, _not_found), do: {:error, {:invalid, errors}}

  def parse({:ok, request}, id_field, not_found) do
    case Ecto.UUID.cast(Map.fetch!(request, id_field)) do
      {:ok, _uuid} -> {:ok, request}
      :error -> {:error, not_found}
    end
  end

  @doc """
  Rejects NUL characters in text fields, as `:invalid_format`: PostgreSQL text
  cannot store them, and a NUL external reference would fingerprint like a
  missing one (step 6.17).
  """
  @spec validate_no_nul(Ecto.Changeset.t(), [atom()]) :: Ecto.Changeset.t()
  def validate_no_nul(changeset, fields) do
    Enum.reduce(fields, changeset, &Ecto.Changeset.validate_format(&2, &1, ~r/\A[^\x00]*\z/))
  end

  @doc """
  Lowercases a UUID, so it fingerprints alike in any case. Any other id is
  kept: the entity it names is not found.
  """
  @spec normalize_uuid(term()) :: term()
  def normalize_uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> uuid
      :error -> id
    end
  end

  @doc """
  The SHA-256 fingerprint of a request's parameters. Each is prefixed by its
  byte size, so no two requests encode alike, and a missing value, `nil`,
  differs from any value. The encoding must never change: fingerprints are
  stored forever.
  """
  @spec fingerprint([String.t() | nil]) :: <<_::256>>
  def fingerprint(parameters) do
    parameters
    |> Enum.map(&(&1 || <<0>>))
    |> Enum.map(&[Integer.to_string(byte_size(&1)), ":", &1])
    |> then(&:crypto.hash(:sha256, &1))
  end

  @doc """
  Records the actor on a validated request, outside its fingerprint, so a
  retry by another actor still returns the original transaction (D28, D52).
  """
  @spec put_actor({:ok, request} | {:error, term()}, actor()) :: {:ok, request} | {:error, term()}
        when request: struct()
  def put_actor({:ok, request}, {:user, user_id, _label}),
    do: {:ok, %{request | acted_by_user_id: user_id}}

  def put_actor({:ok, request}, {:api_key, api_key_id, _label}),
    do: {:ok, %{request | acted_by_api_key_id: api_key_id}}

  def put_actor(result, {:system, _id, _name}), do: result
  def put_actor(result, nil), do: result
  def put_actor({:error, _reason} = error, _actor), do: error
end
