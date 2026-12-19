# What happens when someone messages the gym's automated WhatsApp number.
#
# Nobody at the gym watches this number — it exists to send alerts and
# receipts. So for every incoming message:
#
#   :auto_reply  right away, tell the sender this chat is automated and give
#                them the gym's real WhatsApp number (at most once every
#                AUTO_REPLY_EVERY per sender, so a chatty member is not
#                answered ten times). Plain text is allowed: the sender has
#                just written to us, so WhatsApp's 24-hour window is open.
#
#   :forward     pass what they wrote to the gym's real number (FORWARD_TO).
#                That number has not written to us, so this must be the
#                approved template FORWARD_TEMPLATE. A member usually sends a
#                few messages in a row; the job waits BURST_GAP after each one
#                and only the last message of a burst sends, carrying the
#                whole burst — one WhatsApp on the gym phone, not five.
#
# Switches (Railway variables, all optional):
#   WHATSAPP_AUTO_REPLY=off      stop the auto-reply
#   WHATSAPP_FORWARD=off         stop forwarding
#   WHATSAPP_FORWARD_NUMBERS=... where forwards go, comma separated. The
#                                first one is the gym phone, the number the
#                                auto-reply gives out; the rest (Lakshay) only
#                                get a copy so they know someone wrote.
class WhatsappInboundJob < ApplicationJob
  queue_as :default

  FORWARD_TEMPLATE = 'gym_message_forward'.freeze
  DEFAULT_FORWARD  = '7011409063,9871946454'.freeze # gym phone, Lakshay
  AUTO_REPLY_EVERY = 12.hours
  BURST_GAP        = 30.seconds
  MAX_TEXT         = 700 # a template parameter must stay well under 1024

  def self.forward_numbers
    ENV.fetch('WHATSAPP_FORWARD_NUMBERS', DEFAULT_FORWARD).split(',')
       .map { |n| n.gsub(/\D/, '').last(10) }.select { |n| n.length == 10 }.uniq
  end

  # The gym phone: the number members are told to WhatsApp.
  def self.forward_number
    forward_numbers.first
  end

  def self.pretty(number)
    d = number.to_s.gsub(/\D/, '').last(10)
    d.length == 10 ? "#{d[0..4]} #{d[5..]}" : number.to_s
  end

  def self.auto_reply_text
    gym = pretty(forward_number)
    <<~MSG.strip
      Hi! 👋 This is the *automated* WhatsApp number of Spine Fitness, so nobody reads chats here.

      We have passed your message to the gym team. For a quick reply, please WhatsApp the gym directly on *#{gym}*:
      https://wa.me/91#{forward_number}

      Thank you! 💪
    MSG
  end

  # Called by the webhook for every new incoming message (not reactions).
  def self.schedule(message)
    return if message.nil? || message.reaction?
    return if forward_numbers.include?(message.wi_from_number.to_s.last(10)) # our own phones

    perform_later('auto_reply', message.id) unless off?('WHATSAPP_AUTO_REPLY')
    set(wait: BURST_GAP).perform_later('forward', message.id) unless off?('WHATSAPP_FORWARD')
  end

  def self.off?(var)
    %w[off false 0 no].include?(ENV[var].to_s.strip.downcase)
  end

  def perform(kind, message_id)
    message = TrnWhatsappInbox.find_by(id: message_id)
    return log("message #{message_id} is gone") if message.nil?

    case kind.to_s
    when 'auto_reply' then auto_reply(message)
    when 'forward'    then forward(message)
    end
  rescue StandardError => e
    log("#{kind} for #{message_id} failed: #{e.class}: #{e.message}")
  end

  private

  # ── auto-reply ────────────────────────────────────────────────────────────

  def auto_reply(message)
    number = message.wi_from_number

    recent = TrnWhatsappInbox.outbound
                             .where(wi_compcode: message.wi_compcode, wi_from_number: number, wi_replied_by: nil)
                             .where('wi_received_at >= ?', AUTO_REPLY_EVERY.ago)
                             .where.not(wi_status: 'FAILED')
                             .exists?
    return log("auto-reply to #{number} skipped: already told within #{AUTO_REPLY_EVERY.inspect}") if recent

    text     = self.class.auto_reply_text
    response = Meta::SendWhatsapp.send_text(phone: number, message: text)
    ok       = response[:http_code].to_i.between?(200, 299)

    # Stored like any other outgoing message so the inbox shows it in the
    # thread, marked "Automated", and its ticks update from the webhook.
    TrnWhatsappInbox.create!(
      wi_compcode:     message.wi_compcode,
      wi_from_number:  number,
      wi_member_name:  message.wi_member_name,
      wi_message_type: 'text',
      wi_body:         text,
      wi_wamid:        response.dig(:body, 'messages', 0, 'id'),
      wi_received_at:  Time.current,
      wi_direction:    TrnWhatsappInbox::DIRECTION_OUT,
      wi_status:       ok ? 'SENT' : 'FAILED',
      wi_error:        ok ? nil : error_of(response),
      wi_seen_at:      Time.current
    )
    log("auto-reply to #{number} sent=#{ok}")
  end

  # ── forward to the gym phone ──────────────────────────────────────────────

  def forward(message)
    number = message.wi_from_number
    scope  = TrnWhatsappInbox.inbound
                             .where(wi_compcode: message.wi_compcode, wi_from_number: number)
                             .where.not(wi_message_type: 'reaction')

    # A later message's own job will carry this one.
    return log("forward for #{message.id} left to a newer message") if scope.where('id > ?', message.id).exists?

    burst = collect_burst(scope, message)
    sender = sender_name(message)
    phone  = ApplicationController.helpers.wa_pretty_number(number)
    text   = burst.map { |m| describe(m) }.join(' | ')
    text   = shorten(text) if text.length > MAX_TEXT

    values = [sender, phone, text]
    sent = self.class.forward_numbers.map { |to| forward_to(to, message, values) }
    log("forwarded #{burst.size} message(s) from #{number}: #{sent.count(true)}/#{sent.size} sent")
  end

  def forward_to(to, message, values)
    response = Meta::SendWhatsapp.send_template(phone: to, template: FORWARD_TEMPLATE, body_values: values)
    ok = response[:http_code].to_i.between?(200, 299) && response.dig(:body, 'messages', 0, 'id').present?

    TrnWhatsappLog.create!(
      wl_compcode:        message.wi_compcode,
      wl_member_id:       nil,
      wl_subscription_id: 'FWD',
      wl_template_name:   FORWARD_TEMPLATE,
      wl_message_body:    WhatsappTemplates.render(FORWARD_TEMPLATE, *values),
      wl_sent_at:         Time.current,
      wl_status:          ok ? 'QUEUED' : 'FAILED',
      wl_interakt_msg_id: response.dig(:body, 'messages', 0, 'id'),
      wl_api_response:    response[:raw],
      wl_failed_reason:   ok ? nil : error_of(response)
    )
    log("forward to #{to} sent=#{ok}")
    ok
  end

  # The message plus the ones just before it, as long as each came within
  # BURST_GAP of the next — exactly the messages whose own jobs stood down.
  def collect_burst(scope, last)
    earlier = scope.where('id < ?', last.id).order(id: :desc).limit(20).to_a
    burst   = [last]
    earlier.each do |m|
      break if burst.last.wi_received_at - m.wi_received_at >= BURST_GAP
      burst << m
    end
    burst.reverse
  end

  def sender_name(message)
    member = MstMembersList.find_by(mmbr_compcode: message.wi_compcode,
                                    mmbr_contact: message.wi_from_number.to_s.last(10))
    return "#{member.mmbr_name} (member)" if member

    message.wi_member_name.presence || 'Unknown (not a member)'
  end

  # Cut long text but never through a link, which would then open nothing:
  # links are moved to the end and the words before them trimmed.
  def shorten(text)
    links = text.scan(%r{https?://\S+})
    words = text.gsub(%r{\s*https?://\S+}, '').strip
    room  = MAX_TEXT - links.sum { |l| l.length + 1 } - 1
    words = room.positive? ? "#{words.first(room)}…" : ''
    ([words.presence] + links).compact.join(' ').first(MAX_TEXT)
  end

  # Template parameters may not contain new lines, tabs or long runs of spaces.
  def describe(m)
    body = m.wi_body.to_s.gsub(/[\r\n\t]+/, ' ').squeeze(' ').strip
    label = case m.wi_message_type.to_s
            when 'text'           then nil
            when 'image'          then '[Photo]'
            when 'video'          then '[Video]'
            when 'audio', 'voice' then '[Voice note]'
            when 'document'       then "[Document#{": #{m.wi_media_name}" if m.wi_media_name.present?}]"
            when 'sticker'        then '[Sticker]'
            when 'location'       then '[Location]'
            when 'contacts'       then '[Contact card]'
            else '[A message WhatsApp cannot show here]'
            end
    # Attachments get a private tap-to-open link (see SharedMediaController):
    # the template can only carry text, and staff never log in.
    link = SharedMediaController.url_for(m) if m.wi_media_id.present?
    [label, body.presence, link].compact.join(' ').presence || '[Empty message]'
  end

  def error_of(response)
    response.dig(:body, 'error', 'error_data', 'details').presence ||
      response.dig(:body, 'error', 'message').presence ||
      "HTTP #{response[:http_code]}"
  end

  def log(text)
    Rails.logger.info "[WhatsappInbound] #{text}"
    text
  end
end
