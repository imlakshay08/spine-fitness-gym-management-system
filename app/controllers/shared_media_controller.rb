# The photo, video, GIF, sticker, voice note or document someone sent to the
# automated WhatsApp number, opened from the link in the forwarded message on
# the gym phone — no login, because the point is that staff never have to.
#
# The link is the message's row id plus an HMAC of it ("123.9f2c…"), so it
# cannot be guessed or walked, only works for rows that carry media, and
# stops after LINK_LIFETIME (Meta deletes the file around then anyway).
class SharedMediaController < ApplicationController
  skip_before_action :verify_authenticity_token, raise: false

  LINK_LIFETIME = 30.days
  SIGNATURE_LEN = 20 # hex chars = 80 bits

  def self.token_for(message)
    "#{message.id}.#{signature(message.id)}"
  end

  def self.url_for(message)
    base = ENV.fetch('PUBLIC_APP_URL', 'https://spine-fitness.com').chomp('/')
    "#{base}/m/#{token_for(message)}"
  end

  def self.signature(id)
    OpenSSL::HMAC.hexdigest('SHA256', Rails.application.secret_key_base, "wa-media:#{id}").first(SIGNATURE_LEN)
  end

  before_action :load_message

  # A small page that plays or shows the file on any phone browser.
  def show
    @kind     = media_kind
    @file_url = shared_media_file_path(params[:token])
    @sender   = @message.wi_member_name.presence || helpers.wa_pretty_number(@message.wi_from_number)
    @phone    = helpers.wa_pretty_number(@message.wi_from_number)
    @when     = @message.wi_received_at.in_time_zone('Asia/Kolkata')
    render layout: false
  end

  def file
    data = Meta::SendWhatsapp.download_media(@message.wi_media_id)
    return render(plain: 'This file is no longer available from WhatsApp.', status: :gone) if data.nil?

    send_data data[:data],
              type:        @message.wi_media_mime.presence || data[:mime],
              filename:    @message.wi_media_name.presence || "whatsapp-#{@message.id}",
              disposition: params[:download].present? ? 'attachment' : 'inline'
  end

  private

  def load_message
    response.headers['X-Robots-Tag']  = 'noindex, nofollow'
    response.headers['Cache-Control'] = 'private, no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'

    id, sig = params[:token].to_s.split('.', 2)
    ok = id.to_s.match?(/\A\d+\z/) && sig.present? &&
         ActiveSupport::SecurityUtils.secure_compare(sig, self.class.signature(id.to_i))
    @message = ok ? TrnWhatsappInbox.find_by(id: id.to_i) : nil

    if @message.nil? || @message.wi_media_id.blank?
      render plain: 'This link is not valid.', status: :not_found
    elsif @message.wi_received_at < LINK_LIFETIME.ago
      render plain: 'This link has expired. Files are kept for 30 days.', status: :gone
    end
  end

  def media_kind
    type = @message.wi_message_type.to_s
    mime = @message.wi_media_mime.to_s
    return 'image' if type.in?(%w[image sticker]) || mime.start_with?('image/')
    return 'video' if type == 'video' || mime.start_with?('video/')
    return 'audio' if type.in?(%w[audio voice]) || mime.start_with?('audio/')
    'file'
  end
end
