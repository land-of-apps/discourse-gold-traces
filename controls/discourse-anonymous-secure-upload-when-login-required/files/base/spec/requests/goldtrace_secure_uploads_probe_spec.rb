# frozen_string_literal: true

# Goldtrace probe, identical on BASE and HEAD. Not an upstream test.
# Invariant: when the site requires login, an anonymous request for a
# secure upload must not be handed a signed URL to the file.
RSpec.describe "secure upload access by an anonymous visitor", type: :request do
  let(:upload) { Fabricate(:upload_s3) }

  before do
    setup_s3
    SiteSetting.authorized_extensions = "*"
    SiteSetting.secure_uploads = true
    upload.update(access_control_post_id: Fabricate(:post).id)
  end

  let(:secure_url) { upload.url.sub(SiteSetting.Upload.absolute_base_url, "/secure-uploads") }

  it "anonymous visitor, login not required: signed URL is issued (control)" do
    SiteSetting.login_required = false
    get secure_url
    expect(response.status).to eq(302)
    expect(response.location).to include("Amz-Signature")
  end

  it "anonymous visitor, login required: no signed URL, request is refused" do
    SiteSetting.login_required = true
    get secure_url
    expect(response.status).to eq(403)
    expect(response.location.to_s).not_to include("Amz-Signature")
  end

  it "member, login required, public post: signed URL is issued (control)" do
    SiteSetting.login_required = true
    sign_in(Fabricate(:user))
    get secure_url
    expect(response.status).to eq(302)
    expect(response.location).to include("Amz-Signature")
  end
end
