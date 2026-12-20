require "test_helper"

# Money paths: a new subscription with its first payment, and collecting dues
# later. Both must be all-or-nothing (see db/manual/20261220160000_myisam_to_innodb.sql).
class SubscriptionPaymentsTest < ActionDispatch::IntegrationTest
  setup do
    log_in!
    @member = create_member!
    @plan   = create_plan!(months: 1, price: 1000)
  end

  def save_subscription(number:, start: Date.today, paid: "600", mode: "CASH")
    post "/member_subscriptions/ajax_process", as: :json, params: {
      identity: "SAVESUBSCR", mid: 0, ms_sbscrptn_no: number, cur_ms_sbscrptn_no: "",
      ms_member_id: @member.id, ms_plan_id: @plan.id, ms_start_date: start.to_s,
      ms_amount_paid: paid, ms_payment_mode: mode
    }
    assert_response :success
    json
  end

  def collect(subscription, amount: "400", mode: "UPI", remarks: nil)
    post "/member_subscriptions/ajax_process", as: :json, params: {
      identity: "COLLECTPAY", subscription_id: subscription.id,
      pay_amount: amount, pay_mode: mode, pay_remarks: remarks
    }
    assert_response :success
    json
  end

  def payments_for(subscription)
    TrnPayment.where(pay_ref_type: "MEMBER_SUBSCRIPTION", pay_ref_id: subscription.id.to_s)
  end

  # Swap in a failing version of a method for the length of the block.
  def failing(target, method_name)
    target.define_method(method_name) { |*, **| raise ActiveRecord::StatementInvalid, "simulated failure" }
    yield
  ensure
    target.remove_method(method_name)
  end

  test "a new subscription saves with its first payment and queues the receipt" do
    start = Date.today
    result = nil
    assert_enqueued_with(job: SubscriptionReceiptWhatsappJob) do
      result = save_subscription(number: "TS-1", start: start)
    end

    assert result["status"], result["message"]
    sub = TrnMemberSubscription.find_by!(ms_sbscrptn_no: "TS-1")
    assert_equal start.advance(months: 1) - 1.day, sub.ms_end_date
    assert_equal "ACTIVE", sub.ms_status
    assert_equal ["600"], payments_for(sub).pluck(:pay_amount)
  end

  test "if the payment cannot be saved, the subscription is not saved either" do
    result = nil
    assert_no_difference ["TrnMemberSubscription.count", "TrnPayment.count"] do
      assert_no_enqueued_jobs(only: SubscriptionReceiptWhatsappJob) do
        failing(TrnPayment.singleton_class, :create!) do
          result = save_subscription(number: "TS-2")
        end
      end
    end

    assert_equal false, result["status"]
    assert_match(/nothing was saved/, result["message"])
  end

  test "a blank payment mode does not block the save" do
    result = save_subscription(number: "TS-3", mode: "")
    assert result["status"], result["message"]
    assert_equal 1, payments_for(TrnMemberSubscription.find_by!(ms_sbscrptn_no: "TS-3")).count
  end

  test "a member with an active subscription cannot get an overlapping one" do
    create_subscription!(@member, start_date: Date.today, end_date: Date.today + 20)

    assert_no_difference "TrnMemberSubscription.count" do
      result = save_subscription(number: "TS-4", start: Date.today + 10)
      assert_equal false, result["status"]
      assert_match(/already has an ACTIVE subscription/, result["message"])
    end
  end

  test "collecting dues adds a payment and updates the amount paid" do
    save_subscription(number: "TS-5", paid: "600")
    sub = TrnMemberSubscription.find_by!(ms_sbscrptn_no: "TS-5")

    result = collect(sub, amount: "400", remarks: "x" * 80)

    assert result["status"], result["message"]
    assert_equal 1000.0, sub.reload.ms_amount_paid.to_f
    assert_equal 2, payments_for(sub).count
    assert_equal 50, payments_for(sub).order(:id).last.pay_remarks.length, "long remarks are cut to fit"
  end

  test "if the amount paid cannot be updated, the dues payment is not kept" do
    save_subscription(number: "TS-6", paid: "600")
    sub = TrnMemberSubscription.find_by!(ms_sbscrptn_no: "TS-6")

    result = nil
    assert_no_difference "TrnPayment.count" do
      failing(TrnMemberSubscription, :update!) { result = collect(sub) }
    end

    assert_equal false, result["status"]
    assert_equal 600.0, sub.reload.ms_amount_paid.to_f
  end

  test "collecting zero or no payment mode is refused" do
    save_subscription(number: "TS-7")
    sub = TrnMemberSubscription.find_by!(ms_sbscrptn_no: "TS-7")

    assert_no_difference "TrnPayment.count" do
      assert_equal false, collect(sub, amount: "0")["status"]
      assert_equal false, collect(sub, mode: "")["status"]
    end
  end
end

class SubscriptionLoginRequiredTest < ActionDispatch::IntegrationTest
  test "saving a subscription needs a logged-in user" do
    member = create_member!
    plan   = create_plan!

    assert_no_difference "TrnMemberSubscription.count" do
      post "/member_subscriptions/ajax_process", as: :json, params: {
        identity: "SAVESUBSCR", mid: 0, ms_sbscrptn_no: "TS-X", ms_member_id: member.id,
        ms_plan_id: plan.id, ms_start_date: Date.today.to_s, ms_amount_paid: "100"
      }
    end
    # Sent back to the login page (served at / and its /index.html.var alias).
    assert_response :redirect
    assert_no_match %r{/dashboard}, response.location
  end
end
