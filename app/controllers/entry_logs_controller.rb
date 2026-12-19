# Entry Logs — one day at the gym door, in plain words for the owner:
# who came in, whose finger was switched off or back on, and anything the
# gym laptop ran into (machine busy, internet down, ...).
#
# Entries come from trn_member_attendances (already recorded by the bridge).
# Everything else comes from trn_bridge_events; until that table exists the
# page still works and just shows the entries.
class EntryLogsController < ApplicationController
  before_action :require_login
  before_action :get_user_access_permissions

  ZONE = ActiveSupport::TimeZone['Asia/Kolkata']

  def index
    @compcode = session[:loggedUserCompCode]
    @today    = ZONE.today
    @date     = (Date.iso8601(params[:date].to_s) rescue nil) || @today
    @date     = @today if @date > @today
    @show = %w[problems entries].include?(params[:show]) ? params[:show] : "all"
    @only_problems = @show == "problems"

    items = attendance_items + event_items
    problem = ->(i) { %i[warn bad].include?(i[:tone]) }
    @counts = {
      all:      items.size,
      came_in:  items.count { |i| i[:kind] == :entry },
      off:      items.count { |i| i[:kind] == "member_blocked" },
      back_on:  items.count { |i| i[:kind] == "member_restored" },
      problems: items.count(&problem)
    }
    items = items.select(&problem)                   if @show == "problems"
    items = items.select { |i| i[:kind] == :entry }  if @show == "entries"
    @items  = items.sort_by { |i| i[:at] }.reverse
    # Newest hour first, the way the owner reads the day: "what happened at 6?"
    @hours  = @items.group_by { |i| i[:at].beginning_of_hour }
    @status = laptop_status
  end

  private

  def attendance_items
    rows = TrnMemberAttendance
             .where(att_compcode: @compcode, att_punch_date: @date)
             .order(att_punch_time: :desc)
             .limit(1000)
             .to_a
    names = member_names(rows.map(&:att_member_id))
    rows.map do |a|
      EntryLogs::Sentence.for_attendance(a, names[a.att_member_id.to_s]).merge(kind: :entry)
    end
  end

  def event_items
    return [] unless TrnBridgeEvent.ready?

    day  = ZONE.local(@date.year, @date.month, @date.day)
    rows = TrnBridgeEvent
             .where(be_compcode: @compcode, be_occurred_at: day.beginning_of_day..day.end_of_day)
             .order(be_occurred_at: :desc)
             .limit(1000)
             .to_a
    names = member_names(rows.map(&:be_member_id))
    rows.map do |e|
      EntryLogs::Sentence.for_event(e, names[e.be_member_id.to_s]).merge(kind: e.be_kind)
    end
  rescue StandardError => e
    Rails.logger.warn "[EntryLogs] events unavailable: #{e.class}: #{e.message}"
    []
  end

  # Current names from the members list, so a corrected spelling shows everywhere.
  def member_names(ids)
    ids = ids.compact.map(&:to_s).reject(&:blank?).uniq
    return {} if ids.empty?
    MstMembersList.where(mmbr_compcode: @compcode, id: ids)
                  .pluck(:id, :mmbr_name)
                  .to_h { |id, name| [id.to_s, name] }
  end

  # The one line at the top: is the gym laptop alive?
  def laptop_status
    beat = TrnBridgeHeartbeat.where(bh_compcode: @compcode).order(bh_last_seen: :desc).first
    return { tone: :bad, text: "The gym laptop has never checked in.",
             hint: "Make sure the gym laptop is switched on and connected to the Wi-Fi." } if beat.nil?

    mins = ((Time.current - beat.bh_last_seen) / 60).floor
    if mins <= 10
      { tone: :good, text: "Everything is working. The gym laptop checked in #{mins_text(mins)}." }
    else
      seen = beat.bh_last_seen.in_time_zone(ZONE)
      when_text = seen.to_date == @today ? "at #{EntryLogs::Sentence.clock(seen)}" : seen.strftime('%-d %b at %-l:%M %p')
      { tone: mins <= 60 ? :warn : :bad,
        text: "The gym laptop has not checked in since #{when_text}.",
        hint: "Make sure the gym laptop is switched on and connected to the Wi-Fi. Fingers still open the door, but new entries will not show here." }
    end
  end

  def mins_text(mins)
    case mins
    when 0 then "just now"
    when 1 then "1 minute ago"
    else "#{mins} minutes ago"
    end
  end
end
