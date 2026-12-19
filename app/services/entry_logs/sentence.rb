# Turns attendance rows and bridge events into the plain sentences shown on
# the Entry Logs page.
#
# The page is read by the gym owner, who is not technical, so every line must
# make sense to a 10-year-old: a name, what happened, and — only when someone
# has to do something — what to do. No codes, no "sync", "template", "bridge",
# "device id". Names are repeated instead of using he/she, because we do not
# know which one is right.
#
# Each item: { at:, icon:, tone:, text:, hint: }
#   tone :good (green), :info (grey), :warn (yellow, worth a look), :bad (red, act)
module EntryLogs
  class Sentence
    ZONE = ActiveSupport::TimeZone['Asia/Kolkata']

    def self.for_attendance(att, member_name)
      name = display_name(member_name)
      for_attendance_text(att, name).merge(name: name)
    end

    def self.for_attendance_text(att, name)
      at   = att.att_punch_time.in_time_zone(ZONE)

      case att.att_status.to_s.upcase
      when "ALLOWED"
        item(at, "✅", :good, "#{name} came in.")
      else
        if att.att_reason.to_s =~ /removed/i
          item(at, "⚠️", :warn,
               "#{name} came in, but #{name} is no longer on the members list.",
               "If #{name} should still be a member, add #{name} back in the Members List.")
        else
          item(at, "⚠️", :warn,
               "#{name} came in, but #{name}'s membership has ended.",
               "Please ask #{name} to renew.")
        end
      end
    end

    def self.for_event(ev, member_name)
      name = display_name(member_name || ev.be_member_name)
      for_event_text(ev, name).merge(name: (ev.be_member_id.present? || ev.be_member_name.present?) ? name : nil)
    end

    def self.for_event_text(ev, name)
      at   = ev.be_occurred_at.in_time_zone(ZONE)
      d    = ev.details

      case ev.be_kind
      when "member_blocked"
        item(at, "🔒", :info,
             "#{name}'s membership ended, so #{name}'s finger was switched off on the machine.",
             "It will start working again by itself as soon as #{name} renews.")
      when "member_restored"
        item(at, "🔓", :good, "#{name} renewed, so #{name}'s finger works again.")
      when "restore_failed"
        item(at, "❌", :bad,
             "#{name} renewed, but the machine could not switch #{name}'s finger back on.",
             "It keeps trying every minute. If it still doesn't work, save #{name}'s finger again from the Members List.")
      when "needs_reenrollment"
        item(at, "✋", :warn,
             "#{name} has paid, but the machine does not have #{name}'s finger.",
             "Save #{name}'s finger again: Members List → Enroll Fingerprint.")
      when "block_postponed"
        item(at, "⏳", :info,
             "#{name}'s membership ended, but #{name}'s finger could not be switched off yet.",
             "It will try again in a minute. Nothing to do.")
      when "machine_busy"
        secs = d["seconds"].to_f.round
        secs = 1 if secs < 1
        item(at, "⏳", :warn,
             "The fingerprint machine was busy for #{secs} #{secs == 1 ? 'second' : 'seconds'} while it updated the members list.",
             "Anyone who pressed a finger in that moment just needs to try again.")
      when "sync_error"
        item(at, "⚠️", :bad,
             "The gym laptop had trouble talking to the fingerprint machine.",
             "It keeps trying by itself. If people cannot get in, restart the gym laptop.")
      when "device_connection_lost"
        item(at, "🔌", :bad,
             "The gym laptop lost contact with the fingerprint machine.",
             "Fingers still open the door, but new entries will not show here. Restart the gym laptop to fix this.")
      when "internet_back"
        since = (ZONE.parse(d["down_since"].to_s) rescue nil)
        text  = if since
                  "The gym laptop's internet was off from #{clock(since)} to #{clock(at)}."
                else
                  "The gym laptop's internet was off for a while."
                end
        item(at, "🌐", :warn, text, "Entries from that time were sent once the internet came back. Nothing to do.")
      when "bridge_started"
        item(at, "🔄", :info,
             "The fingerprint program on the gym laptop started.",
             "This happens when the gym laptop is switched on or restarted.")
      when "enroll_started"
        item(at, "🖐️", :info,
             "Saving a new finger for #{name}. #{name} was asked to press the finger on the machine.")
      when "enroll_failed"
        item(at, "❌", :bad, "Saving #{name}'s finger did not work.",
             "Please try again from the Members List.")
      when "enroll_busy"
        item(at, "⏸️", :warn,
             "Someone tried to save #{name}'s finger while another finger was still being saved.",
             "Wait one minute, then try again.")
      when "foreign_site_blocked"
        item(at, "🛡️", :info,
             "Another website tried to use the fingerprint machine. It was blocked.",
             "Nothing to do. This is the safety lock doing its job.")
      else
        item(at, "ℹ️", :info, "The gym laptop said: #{ev.be_kind.to_s.tr('_', ' ')}.")
      end
    end

    # Icon (Font Awesome) and colour for each kind of line on the page.
    LOOKS = {
      "entry_good"             => %w[fa-door-open green],
      "entry_warn"             => %w[fa-id-card amber],
      "member_blocked"         => %w[fa-lock slate],
      "member_restored"        => %w[fa-lock-open green],
      "restore_failed"         => %w[fa-triangle-exclamation red],
      "needs_reenrollment"     => %w[fa-fingerprint amber],
      "block_postponed"        => %w[fa-hourglass-half slate],
      "machine_busy"           => %w[fa-hourglass-half amber],
      "sync_error"             => %w[fa-plug-circle-exclamation red],
      "device_connection_lost" => %w[fa-plug-circle-xmark red],
      "internet_back"          => %w[fa-wifi amber],
      "bridge_started"         => %w[fa-power-off blue],
      "enroll_started"         => %w[fa-fingerprint blue],
      "enroll_failed"          => %w[fa-circle-xmark red],
      "enroll_busy"            => %w[fa-pause amber],
      "foreign_site_blocked"   => %w[fa-shield-halved blue]
    }.freeze

    def self.look(item)
      key = item[:kind] == :entry ? "entry_#{item[:tone] == :good ? 'good' : 'warn'}" : item[:kind].to_s
      LOOKS[key] || %w[fa-circle-info slate]
    end

    def self.display_name(name)
      n = name.to_s.strip
      n.present? && n != "Unknown" ? n : "A member"
    end

    def self.clock(time)
      time.strftime("%-l:%M %p").strip
    end

    def self.item(at, icon, tone, text, hint = nil)
      { at: at, icon: icon, tone: tone, text: text, hint: hint }
    end
  end
end
