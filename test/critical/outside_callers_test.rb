require "test_helper"

# URLs that outside services call with no login: Meta's WhatsApp webhook and
# the cron-job.org schedule. Each is protected by a secret.
class MetaWebhookSignatureTest < ActionDispatch::IntegrationTest
  SECRET = "test-app-secret"
  BODY   = { entry: [] }.to_json

  def deliver(signature)
    headers = { "CONTENT_TYPE" => "application/json" }
    headers["X-Hub-Signature-256"] = signature if signature
    post "/webhooks/meta", params: BODY, headers: headers
    response.status
  end

  def sign(body, secret = SECRET)
    "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", secret, body)
  end

  test "with the app secret set, only correctly signed deliveries are accepted" do
    with_env("WHATSAPP_APP_SECRET" => SECRET) do
      assert_equal 403, deliver(nil)
      assert_equal 403, deliver(sign(BODY, "some-other-secret"))
      assert_equal 403, deliver(sign(BODY + " "))   # body changed after signing
      assert_equal 200, deliver(sign(BODY))
    end
  end

  test "a forged incoming message does not reach the inbox" do
    forged = { entry: [{ changes: [{ value: { messages: [
      { from: "919000000009", id: "wamid.FORGED", timestamp: Time.now.to_i.to_s,
        type: "text", text: { body: "fake" } }
    ] } }] }] }.to_json

    with_env("WHATSAPP_APP_SECRET" => SECRET) do
      assert_no_difference "TrnWhatsappInbox.count" do
        post "/webhooks/meta", params: forged,
             headers: { "CONTENT_TYPE" => "application/json", "X-Hub-Signature-256" => sign(forged, "wrong") }
      end
      assert_response :forbidden
    end
  end
end

class CronTokenTest < ActionDispatch::IntegrationTest
  TOKEN = "test-cron-token-0123456789"

  def sync(token)
    get "/cron/sync_subscription_status", params: token ? { token: token } : {}
    response.status
  end

  test "cron URLs need the right token" do
    with_env("CRON_SECRET" => TOKEN) do
      assert_equal 401, sync(nil)
      assert_equal 401, sync("")
      assert_equal 401, sync("wrong")
      assert_equal 401, sync(TOKEN[0..-2])
      assert_equal 200, sync(TOKEN)
    end
  end

  test "with no secret configured, nothing gets in" do
    with_env("CRON_SECRET" => nil) do
      assert_equal 401, sync(nil)
      assert_equal 401, sync("")
    end
  end

  test "the nightly status sync marks only finished memberships as expired" do
    member   = create_member!
    finished = create_subscription!(member, start_date: Date.today - 40, end_date: Date.today - 1)
    current  = create_subscription!(create_member!, start_date: Date.today, end_date: Date.today + 29)
    finished.update_columns(ms_status: "ACTIVE")   # as if the sync had not run yet

    with_env("CRON_SECRET" => TOKEN) { sync(TOKEN) }

    assert_equal "EXPIRED", finished.reload.ms_status
    assert_equal "ACTIVE",  current.reload.ms_status
  end
end
