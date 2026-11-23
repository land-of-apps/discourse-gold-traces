# frozen_string_literal: true

# Focused goldtrace probe for granular API keys whose scope is restricted to one
# topic. Two questions: can the restriction be satisfied by a query parameter
# (the change under review), and what does the refusal look like to the client.
RSpec.describe "goldtrace api key path scope probe" do
  fab!(:admin)
  fab!(:permitted_topic, :topic)
  fab!(:other_topic, :topic)

  fab!(:permitted_post) { Fabricate(:post, topic: permitted_topic, raw: "permitted topic body") }
  fab!(:other_post) { Fabricate(:post, topic: other_topic, raw: "other topic body") }

  let(:api_key) do
    Fabricate(
      :api_key,
      user: admin,
      created_by: admin,
      api_key_scopes: [
        ApiKeyScope.new(
          resource: "topics",
          action: "read",
          allowed_parameters: {
            topic_id: [permitted_topic.id.to_s],
          },
        ),
      ],
    )
  end

  let(:headers) { { "HTTP_API_KEY" => api_key.key, "HTTP_API_USERNAME" => admin.username } }

  it "control: reads the permitted topic" do
    get "/t/#{permitted_topic.id}.json", headers: headers
    expect(response.status).to eq(200)
    expect(response.parsed_body["id"]).to eq(permitted_topic.id)
  end

  it "does not reveal the other topic when the permitted id is passed as a query parameter" do
    get "/t/#{other_topic.id}.json", params: { topic_id: permitted_topic.id }, headers: headers
    expect(response.status).not_to eq(200)
    expect(response.body).not_to include("other topic body")
  end

  it "refuses the other topic's posts with 403 when the permitted id is passed as a query parameter" do
    get "/t/#{other_topic.id}/posts.json",
        params: {
          topic_id: permitted_topic.id,
        },
        headers: headers
    expect(response.status).to eq(403)
    expect(response.body).not_to include("other topic body")
  end

  it "refuses the other topic's JSON view with 403, like every other scoped refusal" do
    get "/t/#{other_topic.id}.json", headers: headers
    expect(response.status).to eq(403)
    expect(response.parsed_body["errors"]).to be_present
  end

  it "refuses the other topic's HTML view with 403" do
    get "/t/#{other_topic.id}", headers: headers
    expect(response.status).to eq(403)
  end

  it "control: refuses a topic list to an unknown key with 403" do
    get "/latest.json",
        headers: {
          "HTTP_API_KEY" => "not-a-key",
          "HTTP_API_USERNAME" => admin.username,
        }
    expect(response.status).to eq(403)
  end

  it "refuses a topic's JSON view to an unknown key with 403" do
    get "/t/#{other_topic.id}.json",
        headers: {
          "HTTP_API_KEY" => "not-a-key",
          "HTTP_API_USERNAME" => admin.username,
        }
    expect(response.status).to eq(403)
  end
end
