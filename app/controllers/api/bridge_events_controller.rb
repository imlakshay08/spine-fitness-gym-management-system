# POST /api/bridge_events — the gym laptop's bridge reports notable moments
# (see biometric_bridge/event_log.py). They are shown on the Entry Logs page.
#
# Body: { compcode:, device_sn:, events: [ { kind:, at:, member_id:,
#         member_name:, device_user_id:, ...anything else } ] }
#
# Anything other than 200 makes the bridge keep the batch and retry, so this
# answers 503 until the table exists (it is created by hand in TablePlus).
class Api::BridgeEventsController < ApplicationController
  skip_before_action :verify_authenticity_token
  include BridgeAuthentication

  DEVICE_ZONE   = ActiveSupport::TimeZone['Asia/Kolkata'].freeze
  MAX_EVENTS    = 200
  KNOWN_FIELDS  = %w[kind at member_id member_name device_user_id].freeze
  KIND_FORMAT   = /\A[a-z_]{1,40}\z/

  def create
    unless TrnBridgeEvent.ready?
      render json: { status: false, message: "Not ready yet" }, status: :service_unavailable
      return
    end

    compcode  = params[:compcode].to_s.first(12)
    device_sn = params[:device_sn].to_s.first(50)
    events    = Array(params[:events]).first(MAX_EVENTS)
    now       = Time.current

    rows = events.filter_map do |raw|
      e = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
      e = e.transform_keys(&:to_s)
      kind = e["kind"].to_s
      next unless kind.match?(KIND_FORMAT)

      # The laptop sends its own wall clock, which is IST.
      occurred = (DEVICE_ZONE.parse(e["at"].to_s) rescue nil) || now
      occurred = now if occurred > now + 5.minutes   # a laptop clock running fast

      extra = e.except(*KNOWN_FIELDS).transform_values { |v| v.is_a?(String) ? v.first(300) : v }

      {
        be_compcode:       compcode,
        be_device_sn:      device_sn,
        be_kind:           kind,
        be_member_id:      e["member_id"].to_s.first(10).presence,
        be_member_name:    e["member_name"].to_s.first(100).presence,
        be_device_user_id: e["device_user_id"].to_s.first(10).presence,
        be_details:        extra.to_json.first(2000),
        be_occurred_at:    occurred,
        created_at:        now,
        updated_at:        now
      }
    end

    TrnBridgeEvent.insert_all(rows) if rows.any?
    render json: { status: true, saved: rows.size }
  end
end
