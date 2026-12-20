# Builds the test database by copying the *structure* (no rows) of another
# local database.
#
# Why not `rails db:test:prepare`: schema changes here are hand-run SQL files
# (db/manual), so db/schema.rb is years out of date and loading it would give
# the tests the wrong tables. Copying a database that has had every
# db/manual file applied gives the real structure, InnoDB engines included.
#
#   bin/rails test_db:build                       # copies from gymdeck_demo
#   TEST_DB_SOURCE=spinefitness_bckup5 bin/rails test_db:build
#
# Then run the tests:   bin/rails test test/critical
#
# Only table definitions are copied. No member, payment or login data ever
# leaves the source database.
namespace :test_db do
  desc "Recreate the test database from another local database's table structure (no data)"
  task build: :environment do
    require "mysql2"

    config = ActiveRecord::Base.configurations.configs_for(env_name: "test").first.configuration_hash
    target = config[:database].to_s
    source = ENV.fetch("TEST_DB_SOURCE", "gymdeck_demo")
    dev_db = ActiveRecord::Base.configurations.configs_for(env_name: "development").first&.configuration_hash&.dig(:database).to_s

    # This drops the target, so be very sure it is a throwaway test database.
    abort "Refusing: test database #{target.inspect} must end in _test" unless target.end_with?("_test")
    abort "Refusing: test database is the same as #{source.inspect}"   if target == source
    abort "Refusing: test database is the development database"         if target == dev_db

    client = Mysql2::Client.new(host: config[:host], port: config[:port],
                                username: config[:username], password: config[:password])
    q = ->(name) { "`#{name.to_s.gsub('`', '``')}`" }

    tables = client.query(<<~SQL).map { |r| r["TABLE_NAME"] }
      SELECT TABLE_NAME FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = '#{client.escape(source)}' AND TABLE_TYPE = 'BASE TABLE'
      ORDER BY TABLE_NAME
    SQL
    abort "Source database #{source.inspect} has no tables" if tables.empty?

    client.query("DROP DATABASE IF EXISTS #{q[target]}")
    client.query("CREATE DATABASE #{q[target]} CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci")
    client.query("USE #{q[target]}")
    client.query("SET FOREIGN_KEY_CHECKS = 0")

    tables.each do |t|
      ddl = client.query("SHOW CREATE TABLE #{q[source]}.#{q[t]}").first["Create Table"]
      client.query(ddl.sub(/ AUTO_INCREMENT=\d+/, ""))
    end

    # Rails refuses to run with pending migrations, so record the same ones
    # as applied.
    client.query("INSERT INTO schema_migrations (version) SELECT version FROM #{q[source]}.schema_migrations")
    if tables.include?("ar_internal_metadata")
      now = Time.now.utc.strftime("%Y-%m-%d %H:%M:%S")
      client.query("INSERT INTO ar_internal_metadata (`key`, `value`, created_at, updated_at) " \
                   "VALUES ('environment', 'test', '#{now}', '#{now}')")
    end
    client.query("SET FOREIGN_KEY_CHECKS = 1")

    not_innodb = client.query(<<~SQL).map { |r| r["TABLE_NAME"] }
      SELECT TABLE_NAME FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = '#{client.escape(target)}' AND ENGINE <> 'InnoDB'
    SQL

    puts "Built #{target} from #{source}: #{tables.size} tables, structure only."
    puts "WARNING: not InnoDB, so test rollbacks will not undo writes there: #{not_innodb.join(', ')}" if not_innodb.any?
  ensure
    client&.close
  end
end
