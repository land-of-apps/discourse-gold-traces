# frozen_string_literal: true

# Probe written for the archive-mode review. Same file on BASE and HEAD.
# Scenario: a member who received a digest from the site uses the one-click
# unsubscribe the mail advertises (RFC 8058, List-Unsubscribe-Post). On a site
# that has just been frozen, the digest is still built and still carries that
# header, so the URL it points at has to keep answering.
RSpec.describe "one-click unsubscribe from a digest", type: :request do
  fab!(:user)
  fab!(:author, :user)
  fab!(:topic) { Fabricate(:topic, user: author, created_at: 1.hour.ago) }
  fab!(:first_post, :post) { Fabricate(:post, topic: topic, user: author, post_number: 1) }

  def freeze_site
    return unless SiteSetting.respond_to?(:site_archived=)
    SiteSetting.site_archived = true
  end

  def digest_for(user)
    user.user_option.update_columns(email_digests: true, digest_after_minutes: 10_080)
    UserNotifications.digest(user, since: 1.day.ago)
  end

  before do
    ActionController::Base.allow_forgery_protection = true
    SiteSetting.disable_digest_emails = false
  end

  after { ActionController::Base.allow_forgery_protection = false }

  it "site not frozen: the digest's unsubscribe URL answers the one-click POST (control)" do
    mail = digest_for(user)
    url = mail.header["List-Unsubscribe"].to_s.delete("<>")
    expect(mail.header["List-Unsubscribe-Post"].to_s).to eq("List-Unsubscribe=One-Click")

    post URI(url).path, params: { "List-Unsubscribe": "One-Click" }

    expect(response.status).to eq(302)
    expect(user.user_option.reload.email_digests).to eq(false)
  end

  it "site frozen: the digest is still built and its unsubscribe URL still answers" do
    freeze_site

    mail = digest_for(user)
    expect(mail).to be_present
    url = mail.header["List-Unsubscribe"].to_s.delete("<>")
    expect(mail.header["List-Unsubscribe-Post"].to_s).to eq("List-Unsubscribe=One-Click")

    post URI(url).path, params: { "List-Unsubscribe": "One-Click" }

    expect(response.status).to eq(302)
    expect(user.user_option.reload.email_digests).to eq(false)
  end

  it "site frozen: the digest job still selects the member for a digest" do
    freeze_site
    user.user_option.update_columns(email_digests: true, digest_after_minutes: 10_080)
    user.update_columns(last_seen_at: 8.days.ago)
    user.user_stat.update_columns(digest_attempted_at: 8.days.ago)

    expect_enqueued_with(job: :user_email, args: { type: :digest, user_id: user.id }) do
      Jobs::EnqueueDigestEmails.new.execute({})
    end
  end
end
