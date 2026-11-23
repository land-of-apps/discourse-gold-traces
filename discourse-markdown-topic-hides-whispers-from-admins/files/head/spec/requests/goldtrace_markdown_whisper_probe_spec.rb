# frozen_string_literal: true

# Focused probe: does the Markdown topic view show a reader the same posts as the
# JSON topic view? The whisper rule is the one place the two could disagree, so the
# reader is an admin who is not in the whispers_allowed_groups (Roleable#whisperer?
# says admins always see whispers) and, as a control, a plain member of that group.
RSpec.describe "Markdown topic view whisper visibility" do
  fab!(:admin)
  fab!(:whisperers_group, :group)
  fab!(:whisperer, :user)
  fab!(:author, :user)
  fab!(:topic) { Fabricate(:topic, user: author) }
  fab!(:first_post, :post) { Fabricate(:post, topic: topic, user: author, raw: "visible body") }
  fab!(:whisper) do
    Fabricate(
      :post,
      topic: topic,
      user: author,
      post_type: Post.types[:whisper],
      raw: "whisper body",
    )
  end

  before do
    whisperers_group.add(whisperer)
    SiteSetting.whispers_allowed_groups = whisperers_group.id.to_s
    SiteSetting.experimental_markdown_endpoints = true if SiteSetting.respond_to?(
      :experimental_markdown_endpoints=,
    )
  end

  def markdown_available?
    SiteSetting.respond_to?(:experimental_markdown_endpoints=)
  end

  context "as an admin outside the whisper group" do
    before { sign_in(admin) }

    it "shows the whisper in the JSON topic view and the JSON post permalink" do
      get "/t/#{topic.slug}/#{topic.id}.json"
      expect(response.status).to eq(200)
      numbers = response.parsed_body["post_stream"]["posts"].map { |p| p["post_number"] }
      expect(numbers).to include(whisper.post_number)

      get "/t/#{topic.slug}/#{topic.id}/#{whisper.post_number}.json"
      expect(response.status).to eq(200)
    end

    it "shows the whisper in the Markdown topic view" do
      skip "no markdown endpoint on this revision" unless markdown_available?
      get "/t/#{topic.slug}/#{topic.id}.md"
      expect(response.status).to eq(200)
      expect(response.body).to include("visible body")
      expect(response.body).to include("**Posts on this page:** 2")
      expect(response.body).to include("whisper body")
    end

    it "answers the Markdown permalink of the whisper" do
      skip "no markdown endpoint on this revision" unless markdown_available?
      get "/t/#{topic.slug}/#{topic.id}/#{whisper.post_number}.md"
      expect(response.status).to eq(200)
    end
  end

  context "as a member of the whisper group" do
    before { sign_in(whisperer) }

    it "shows the whisper in both views" do
      get "/t/#{topic.slug}/#{topic.id}.json"
      numbers = response.parsed_body["post_stream"]["posts"].map { |p| p["post_number"] }
      expect(numbers).to include(whisper.post_number)

      skip "no markdown endpoint on this revision" unless markdown_available?
      get "/t/#{topic.slug}/#{topic.id}.md"
      expect(response.status).to eq(200)
      expect(response.body).to include("whisper body")
    end
  end
end
