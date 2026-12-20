require "test_helper"

# What the gym laptop's bridge asks the site: who may enter, and what happened
# when a finger was scanned. Getting this wrong either locks out a paying
# member or lets an expired one in.
class FingerprintAccessTest < ActionDispatch::IntegrationTest
  def access_list
    get "/api/access_status", params: { compcode: COMPCODE, device_sn: DEVICE_SN }
    assert_response :success
    json["users"].to_h { |u| [u["device_user_id"], u["access"]] }
  end

  def punch(device_user_id)
    post "/api/biometric_attendances", as: :json, params: {
      compcode: COMPCODE, device_sn: DEVICE_SN, user_id: device_user_id,
      timestamp: Time.current.in_time_zone("Asia/Kolkata").strftime("%Y-%m-%d %H:%M:%S")
    }
    json
  end

  test "active members are allowed, expired and removed members are blocked" do
    active  = create_member!(name: "Active")
    expired = create_member!(name: "Expired")
    removed = create_member!(name: "Removed", status: MstMembersList::STATUS_REMOVED)

    create_subscription!(active,  start_date: Date.today - 10, end_date: Date.today + 20)
    create_subscription!(expired, start_date: Date.today - 40, end_date: Date.today - 1)
    create_subscription!(removed, start_date: Date.today - 10, end_date: Date.today + 20)

    create_mapping!(active,  device_user_id: 101)
    create_mapping!(expired, device_user_id: 102)
    create_mapping!(removed, device_user_id: 103)

    assert_equal({ "101" => "ALLOW", "102" => "DENY", "103" => "DENY" }, access_list)
  end

  test "the last day of a membership still lets the member in" do
    member = create_member!
    create_subscription!(member, start_date: Date.today - 29, end_date: Date.today)
    create_mapping!(member, device_user_id: 104)

    assert_equal "ALLOW", access_list["104"]
  end

  test "renewing an expired member lets their finger work again" do
    member = create_member!
    create_subscription!(member, start_date: Date.today - 40, end_date: Date.today - 1)
    create_mapping!(member, device_user_id: 105)
    assert_equal "DENY", access_list["105"]

    create_subscription!(member, start_date: Date.today, end_date: Date.today + 29)
    assert_equal "ALLOW", access_list["105"]
  end

  test "a scan is recorded as allowed or denied, once per day" do
    ok      = create_member!(name: "Ok")
    lapsed  = create_member!(name: "Lapsed")
    create_subscription!(ok,     start_date: Date.today - 5,  end_date: Date.today + 25)
    create_subscription!(lapsed, start_date: Date.today - 40, end_date: Date.today - 2)
    create_mapping!(ok,     device_user_id: 201)
    create_mapping!(lapsed, device_user_id: 202)

    assert_equal "ALLOWED", punch(201)["access"]
    assert_equal "DENIED",  punch(202)["access"]
    assert_equal "Subscription expired",
                 TrnMemberAttendance.find_by!(att_member_id: lapsed.id.to_s).att_reason

    assert_no_difference "TrnMemberAttendance.count" do
      assert_equal "Duplicate ignored", punch(201)["message"]
    end
  end

  test "a scan from an unmapped finger is not recorded" do
    assert_no_difference "TrnMemberAttendance.count" do
      post "/api/biometric_attendances", as: :json,
           params: { compcode: COMPCODE, device_sn: DEVICE_SN, user_id: "999" }
    end
    assert_response :not_found
  end
end

# The bridge sends a bearer token. With BIOMETRIC_AUTH_ENFORCE=true a call
# without it must be refused; without the switch it is only logged.
class BridgeTokenTest < ActionDispatch::IntegrationTest
  TOKEN = "test-bridge-token"

  def call_with(header)
    get "/api/access_status", params: { compcode: COMPCODE, device_sn: DEVICE_SN },
        headers: header ? { "Authorization" => header } : {}
    response.status
  end

  test "with enforcement on, only the right token gets through" do
    with_env("BIOMETRIC_API_TOKEN" => TOKEN, "BIOMETRIC_AUTH_ENFORCE" => "true") do
      assert_equal 401, call_with(nil)
      assert_equal 401, call_with("Bearer wrong-token")
      assert_equal 200, call_with("Bearer #{TOKEN}")
    end
  end

  test "with enforcement off, calls without a token still work" do
    with_env("BIOMETRIC_API_TOKEN" => TOKEN, "BIOMETRIC_AUTH_ENFORCE" => nil) do
      assert_equal 200, call_with(nil)
    end
  end
end

# The fingerprint machine's own push protocol (/iclock) can only be checked by
# the serial number it reports.
class DeviceSerialTest < ActionDispatch::IntegrationTest
  test "only listed fingerprint machines are accepted" do
    with_env("DEVICE_SERIALS" => "#{DEVICE_SN}, OTHER123") do
      get "/iclock/cdata", params: { SN: "STRANGER" }
      assert_response :unauthorized

      get "/iclock/cdata"
      assert_response :unauthorized

      get "/iclock/cdata", params: { SN: DEVICE_SN }
      assert_response :success
    end
  end

  test "a punch pushed by an unknown machine is not recorded" do
    member = create_member!
    create_subscription!(member, start_date: Date.today, end_date: Date.today + 29)
    create_mapping!(member, device_user_id: 301)
    now = Time.current.in_time_zone("Asia/Kolkata").strftime("%Y-%m-%d %H:%M:%S")

    with_env("DEVICE_SERIALS" => DEVICE_SN) do
      assert_no_difference "TrnMemberAttendance.count" do
        post "/iclock/cdata?SN=STRANGER", params: "301\t#{now}\t0\t1",
             headers: { "CONTENT_TYPE" => "text/plain" }
      end
      assert_response :unauthorized

      assert_difference "TrnMemberAttendance.count", 1 do
        post "/iclock/cdata?SN=#{DEVICE_SN}", params: "301\t#{now}\t0\t1",
             headers: { "CONTENT_TYPE" => "text/plain" }
      end
      assert_response :success
    end
  end
end
