ENV['RAILS_ENV'] ||= 'test'
require_relative "../config/environment"
require "rails/test_help"

# Last line of defence: every test writes to this database, so make sure it is
# the throwaway one and never a copy of real gym data.
test_db = ActiveRecord::Base.connection_db_config.database.to_s
abort "Tests must run against a *_test database, not #{test_db.inspect}" unless test_db.end_with?("_test")

# Build the database first with:  bin/rails test_db:build
# Run the tests with:             bin/rails test test/critical
#
# There are no fixture files: the old test/fixtures folder is scaffolding from
# another project. Each test creates the few rows it needs with the helpers
# below, inside a transaction that is rolled back afterwards.
module GymTestData
  COMPCODE  = "SF".freeze
  DEVICE_SN = "TESTSN001".freeze
  PASSWORD  = "test-password-1".freeze

  def create_admin!(username: "test_admin")
    User.create!({
      username: username, firstname: "Test", lastname: "Admin",
      usercompcode: COMPCODE, usertype: "admin", userstatus: "Y",
      designation: "", sewdepart: "", faculty: 0, userdate: Date.today
    }.merge(User.password_attributes(PASSWORD)))
  end

  def create_member!(name: "Test Member", status: MstMembersList::STATUS_ON_ROLL)
    MstMembersList.create!(
      mmbr_compcode: COMPCODE, mmbr_name: name, mmbr_status: status,
      mmbr_contact: "9000000001", mmbr_gender: "M", mmbr_mrtl_stats: "",
      mmbr_entry_date: Date.today, mmbr_join_date: Date.today
    )
  end

  def create_plan!(months: 1, price: 1000)
    MstMembershipPlan.create!(
      plan_compcode: COMPCODE, plan_name: "#{months} month", plan_duration_months: months.to_s,
      plan_mrp_amount: price.to_s, plan_final_amount: price.to_s, plan_amount: price.to_s, plan_is_open: 0
    )
  end

  def create_subscription!(member, start_date:, end_date:, plan: nil, number: nil)
    TrnMemberSubscription.create!(
      ms_compcode: COMPCODE, ms_member_id: member.id.to_s, ms_plan_id: plan&.id.to_s,
      ms_sbscrptn_no: number || "TS#{SecureRandom.hex(3)}",   # column holds 8 characters
      ms_start_date: start_date, ms_end_date: end_date,
      ms_status: end_date < Date.today ? "EXPIRED" : "ACTIVE", ms_amount_paid: "0"
    )
  end

  def create_mapping!(member, device_user_id:, active: "Y")
    TrnMemberBiometricMapping.create!(
      mbm_compcode: COMPCODE, mbm_member_id: member.id.to_s, mbm_device_sn: DEVICE_SN,
      mbm_device_user_id: device_user_id.to_s, mbm_uid: device_user_id.to_i, mbm_is_active: active
    )
  end

  # Runs the block with ENV keys set (nil removes one), then restores them.
  def with_env(vars)
    saved = vars.keys.to_h { |k| [k, ENV[k]] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end

class ActiveSupport::TestCase
  include GymTestData
end

class ActionDispatch::IntegrationTest
  include GymTestData
  include ActiveJob::TestHelper

  def log_in!(user = create_admin!)
    post "/login", params: { userName: user.username, userPassword: PASSWORD }
    assert_response :redirect
    assert_match %r{/dashboard\z}, response.location, "login failed"
    user
  end

  def json
    JSON.parse(response.body)
  end
end
