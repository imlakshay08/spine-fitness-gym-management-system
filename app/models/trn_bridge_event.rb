# A notable moment reported by the gym laptop's bridge, shown on Entry Logs.
# The table is created by hand (db/manual/20261219190000_bridge_events.sql),
# so everything that touches it first asks ready? — until the SQL has been run
# the API answers 503 (the bridge keeps the events and retries) and the page
# simply shows entries without them.
class TrnBridgeEvent < ApplicationRecord
  RECHECK_AFTER = 60 # seconds; lets the page start working right after the SQL is run

  def self.ready?
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    if @ready.nil? || (!@ready && now - @checked_at.to_f > RECHECK_AFTER)
      @checked_at = now
      @ready = connection.data_source_exists?(table_name)
    end
    @ready
  rescue StandardError
    false
  end

  def details
    @details ||= (JSON.parse(be_details.to_s) rescue {}) || {}
  end
end
