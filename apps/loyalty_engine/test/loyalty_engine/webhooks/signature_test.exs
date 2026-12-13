defmodule LoyaltyEngine.Webhooks.SignatureTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias LoyaltyEngine.Webhooks.Signature

  test "[BE_8_2] signs as the Standard Webhooks specification's example" do
    assert Signature.sign(
             "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw",
             "msg_p5jXN8AQM9LWM0D4loKWxJek",
             1_614_265_330,
             ~s({"test": 2432232314})
           ) == "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE="
  end

  test "[BE_8_2] identifies, dates, and signs a delivery in its headers" do
    secret = "whsec_" <> Base.encode64(:binary.copy(<<1>>, 32))

    assert Signature.headers(secret, "evt_1", 1_700_000_000, "{}") == [
             {"webhook-id", "evt_1"},
             {"webhook-timestamp", "1700000000"},
             {"webhook-signature", Signature.sign(secret, "evt_1", 1_700_000_000, "{}")}
           ]
  end

  describe "verifying a delivery" do
    setup do
      secret = "whsec_" <> Base.encode64(:binary.copy(<<1>>, 32))
      now = 1_700_000_000
      body = ~s({"id":"evt_1"})

      %{
        secret: secret,
        now: now,
        body: body,
        headers: Signature.headers(secret, "evt_1", now, body)
      }
    end

    test "[BE_8_4] accepts a delivery signed with the partner's secret", ctx do
      assert Signature.verify(ctx.secret, ctx.headers, ctx.body, ctx.now) == :ok
      assert Signature.verify(ctx.secret, ctx.headers, ctx.body, ctx.now + 299) == :ok
    end

    test "[BE_8_4] rejects a changed body, another secret, or a changed id", ctx do
      other = "whsec_" <> Base.encode64(:binary.copy(<<2>>, 32))
      changed_id = List.keyreplace(ctx.headers, "webhook-id", 0, {"webhook-id", "evt_2"})

      assert Signature.verify(ctx.secret, ctx.headers, ~s({"id":"evt_2"}), ctx.now) ==
               {:error, :invalid_signature}

      assert Signature.verify(other, ctx.headers, ctx.body, ctx.now) ==
               {:error, :invalid_signature}

      assert Signature.verify(ctx.secret, changed_id, ctx.body, ctx.now) ==
               {:error, :invalid_signature}
    end

    test "[BE_8_4] rejects a timestamp more than 5 minutes from the clock", ctx do
      assert Signature.verify(ctx.secret, ctx.headers, ctx.body, ctx.now + 301) ==
               {:error, :expired}

      assert Signature.verify(ctx.secret, ctx.headers, ctx.body, ctx.now - 301) ==
               {:error, :expired}
    end

    test "[BE_8_4] accepts any of several signatures, and rejects missing headers", ctx do
      {"webhook-signature", signature} = List.keyfind(ctx.headers, "webhook-signature", 0)

      several =
        List.keyreplace(
          ctx.headers,
          "webhook-signature",
          0,
          {"webhook-signature", "v1,b2xk " <> signature}
        )

      assert Signature.verify(ctx.secret, several, ctx.body, ctx.now) == :ok

      assert Signature.verify(
               ctx.secret,
               List.keydelete(ctx.headers, "webhook-id", 0),
               ctx.body,
               ctx.now
             ) ==
               {:error, :missing_headers}

      bad_time =
        List.keyreplace(ctx.headers, "webhook-timestamp", 0, {"webhook-timestamp", "soon"})

      assert Signature.verify(ctx.secret, bad_time, ctx.body, ctx.now) ==
               {:error, :missing_headers}
    end
  end
end
