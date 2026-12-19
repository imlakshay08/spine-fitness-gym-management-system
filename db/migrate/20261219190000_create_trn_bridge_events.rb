class CreateTrnBridgeEvents < ActiveRecord::Migration[7.1]
  # Notable moments reported by the gym laptop's bridge (a finger switched off
  # or back on, the machine busy, the internet down, an enrollment), shown in
  # plain words on the Entry Logs page. See db/manual/20261219190000_bridge_events.sql.
  def change
    create_table :trn_bridge_events do |t|
      t.string   :be_compcode,       limit: 12,  null: false, default: ""
      t.string   :be_device_sn,      limit: 50,  null: false, default: ""
      t.string   :be_kind,           limit: 40,  null: false, default: ""
      t.string   :be_member_id,      limit: 10
      t.string   :be_member_name,    limit: 100
      t.string   :be_device_user_id, limit: 10
      t.text     :be_details
      t.datetime :be_occurred_at,    null: false
      t.timestamps
    end
    add_index :trn_bridge_events, [:be_compcode, :be_occurred_at], name: "idx_bridge_events_comp_time"
  end
end
