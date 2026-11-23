# frozen_string_literal: true

RSpec.describe UserNotifications do
  describe "invitation email with Markdown in the topic title" do
    fab!(:inviter) { Fabricate(:user, trust_level: TrustLevel[2]) }
    fab!(:invitee, :user)

    def invitation_html(title)
      post = Fabricate(:private_message_post, recipient: inviter)
      post.topic.update!(title: title)
      post.topic.invite(inviter, invitee.username)
      notification = invitee.notifications.find_by!(topic_id: post.topic_id)
      mail =
        UserNotifications.user_invited_to_private_message(
          invitee,
          notification_type: "invited_to_private_message",
          notification_data_hash: notification.data_hash,
          post: notification.post,
        )
      [post.topic, Nokogiri::HTML5.fragment(Email::Renderer.new(mail).html)]
    end

    it "keeps HTML in the title as text" do
      topic, html = invitation_html(%(<img src="x" onerror="alert(1)"> Meeting & planning))

      expect(html.css("[onerror], img[src='x']")).to be_empty
      expect(html.text).to include(topic.title)
    end

    it "links only to the topic when the title closes the Markdown link early" do
      topic, html = invitation_html("Payout schedule](https://evil.example/login) [see here")

      hrefs = html.css("a").map { |link| link["href"] }
      expect(hrefs).not_to include("https://evil.example/login")
      expect(hrefs).to include(topic.url)
      expect(html.text).to include(topic.title)
    end

    it "does not fetch a remote image named in the title" do
      topic, html = invitation_html("Weekly sync ![](https://evil.example/open.gif) agenda")

      expect(html.css("img").map { |img| img["src"] }).not_to include(
        "https://evil.example/open.gif",
      )
      expect(html.text).to include(topic.title)
    end
  end
end
