require_relative 'boot'

require 'rails/all'

Bundler.require(*Rails.groups)

module Ihm
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 5.1

    # Autoload lib folder
    config.autoload_paths += %W(#{config.root}/lib)

    # Background jobs (receipts, WhatsApp auto-reply/forward, reminders).
    #
    #   SOLID_QUEUE=on   jobs are stored in MySQL (solid_queue_* tables) and run
    #                    inside the web process (see config/puma.rb). A deploy
    #                    or restart no longer loses a queued or delayed job:
    #                    it simply runs once the app is back.
    #   anything else    the old :async adapter, jobs live only in memory.
    #
    # Needs db/manual/20261220100000_solid_queue_tables.sql run first.
    config.active_job.queue_adapter = ENV['SOLID_QUEUE'].to_s.strip.downcase == 'on' ? :solid_queue : :async
  end
end
