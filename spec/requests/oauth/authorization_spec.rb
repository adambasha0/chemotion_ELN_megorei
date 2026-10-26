# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'OAuth authorization endpoint' do
  include Warden::Test::Helpers

  let(:user) { create(:person) }
  let(:client) { create_oauth_client }
  let(:authorize_params) do
    { response_type: 'code', client_id: client.client_id, redirect_uri: OauthHelpers::REDIRECT_URI, state: 'st4te',
      code_challenge: pkce_challenge, code_challenge_method: 'S256', resource: Oauth::Metadata.resource_url }
  end
  let(:consent) do
    authorize_params.merge(decision: 'allow', expires_in_days: '30', agent_permissions: read_permissions.to_json)
  end

  after { Warden.test_reset! }

  it 'sends a visitor to the sign-in page first' do
    get '/oauth/authorize', params: authorize_params
    expect(response).to redirect_to('/users/sign_in')
  end

  context 'when signed in with agent access and two-factor authentication' do
    include_context 'with MCP agent access'

    before do
      user.update_columns(otp_required_for_login: true) # rubocop:disable Rails/SkipsModelValidations
      login_as(user, scope: :user)
    end

    it 'shows the consent page with the client name' do
      get '/oauth/authorize', params: authorize_params
      props = JSON.parse(Nokogiri::HTML(response.body).at_css('#OauthConsent')['data-props'])
      expect(props).to include('client' => hash_including('name' => 'Test App'), 'blocked' => nil)
    end

    it 'forbids framing the consent page' do
      get '/oauth/authorize', params: authorize_params
      expect(response.headers['X-Frame-Options']).to eq 'DENY'
    end

    it 'redirects an allowed consent with a code, the state and the issuer' do
      post '/oauth/authorize', params: consent
      expect(redirect_params).to include('code' => start_with('chemoauth_code_'), 'state' => 'st4te',
                                         'iss' => Oauth::Metadata.issuer)
    end

    it 'stores the chosen permissions with the code, not a token yet' do
      expect { post '/oauth/authorize', params: consent }
        .to change(OauthAuthorizationCode, :count).by(1).and(not_change(ApiToken, :count))
      expect(OauthAuthorizationCode.last.agent_permissions).to include('access' => 'read')
    end

    it 'redirects a denial with access_denied' do
      post '/oauth/authorize', params: consent.merge(decision: 'deny')
      expect(redirect_params).to include('error' => 'access_denied', 'state' => 'st4te')
    end

    it 'shows invalid permissions on the consent page again' do
      post '/oauth/authorize', params: consent.merge(agent_permissions: { access: 'admin' }.to_json)
      expect([response.status, response.body]).to match [422, include('access must be read or write')]
    end

    it 'refuses a validity out of range' do
      post '/oauth/authorize', params: consent.merge(expires_in_days: '601')
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'requires the CSRF token on the consent' do
      ActionController::Base.allow_forgery_protection = true
      expect { post '/oauth/authorize', params: consent }.to raise_error(ActionController::InvalidAuthenticityToken)
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    it 'shows an unknown client to the user instead of redirecting' do
      get '/oauth/authorize', params: authorize_params.merge(client_id: 'dcr_unknown')
      expect([response.status, response.body]).to match [400, include('not registered')]
    end

    it 'does not redirect to an unregistered redirect_uri' do
      get '/oauth/authorize', params: authorize_params.merge(redirect_uri: 'https://evil.example/cb')
      expect([response.status, response.location]).to eq [400, nil]
    end

    it 'matches a loopback redirect URI on any port' do
      native = create_oauth_client(application_type: 'native', redirect_uris: ['http://localhost/callback'])
      post '/oauth/authorize', params: consent.merge(client_id: native.client_id,
                                                     redirect_uri: 'http://localhost:53682/callback')
      expect(response.location).to start_with('http://localhost:53682/callback?code=')
    end

    it 'requires PKCE with S256' do
      get '/oauth/authorize', params: authorize_params.merge(code_challenge_method: 'plain')
      expect(redirect_params).to include('error' => 'invalid_request', 'state' => 'st4te')
    end

    it 'refuses a resource other than the MCP endpoint' do
      get '/oauth/authorize', params: authorize_params.merge(resource: "#{Oauth::Metadata.issuer}/api/v1/samples")
      expect(redirect_params['error']).to eq 'invalid_target'
    end

    it 'refuses another response_type' do
      get '/oauth/authorize', params: authorize_params.merge(response_type: 'token')
      expect(redirect_params['error']).to eq 'unsupported_response_type'
    end
  end

  context 'when agent access is off' do
    before do
      user.update_columns(otp_required_for_login: true) # rubocop:disable Rails/SkipsModelValidations
      login_as(user, scope: :user)
    end

    it 'explains it on the consent page' do
      get '/oauth/authorize', params: authorize_params
      expect(response.body).to include('agentAccess')
    end

    it 'refuses the consent' do
      post '/oauth/authorize', params: consent
      expect([redirect_params['error'], OauthAuthorizationCode.count]).to eq ['access_denied', 0]
    end
  end

  context 'without two-factor authentication' do
    include_context 'with MCP agent access'

    before { login_as(user, scope: :user) }

    it 'refuses the consent' do
      post '/oauth/authorize', params: consent
      expect(redirect_params).to include('error' => 'access_denied', 'error_description' => include('two-factor'))
    end
  end

  describe 'a Client ID Metadata Document' do
    include_context 'with MCP agent access'

    let(:document_url) { 'https://client.example/oauth/metadata.json' }
    let(:document) do
      { client_id: document_url, client_name: 'Doc Client', redirect_uris: [OauthHelpers::REDIRECT_URI],
        token_endpoint_auth_method: 'none' }
    end
    let(:params) { authorize_params.merge(client_id: document_url) }

    before do
      user.update_columns(otp_required_for_login: true) # rubocop:disable Rails/SkipsModelValidations
      login_as(user, scope: :user)
      allow(Oauth::ClientMetadataFetcher).to receive(:resolve).and_return(['93.184.216.34'])
    end

    it 'is fetched and its client named on the consent page' do
      stub_request(:get, document_url).to_return(body: document.to_json)
      get '/oauth/authorize', params: params
      expect(response.body).to include('Doc Client')
    end

    it 'is cached' do
      stub_request(:get, document_url).to_return(body: document.to_json)
      2.times { get '/oauth/authorize', params: params }
      expect(a_request(:get, document_url)).to have_been_made.once
    end

    it 'may prefer private_key_jwt when it also supports none' do
      chatgpt_style = document.merge(token_endpoint_auth_method: 'private_key_jwt',
                                     token_endpoint_auth_methods_supported: %w[none private_key_jwt])
      stub_request(:get, document_url).to_return(body: chatgpt_style.to_json)
      get '/oauth/authorize', params: params
      expect(response).to have_http_status(:ok)
    end

    it 'must allow public client authentication' do
      confidential = document.merge(token_endpoint_auth_method: 'private_key_jwt')
      stub_request(:get, document_url).to_return(body: confidential.to_json)
      get '/oauth/authorize', params: params
      expect([response.status, response.body]).to match [400, include('Only public clients')]
    end

    it 'must name itself as client_id' do
      stub_request(:get, document_url).to_return(body: document.merge(client_id: 'https://other.example/x').to_json)
      get '/oauth/authorize', params: params
      expect([response.status, response.body]).to match [400, include('different client_id')]
    end

    it 'is not fetched from a private address' do
      allow(Oauth::ClientMetadataFetcher).to receive(:resolve).and_return(['10.0.0.5'])
      get '/oauth/authorize', params: params
      expect(response).to have_http_status(:bad_request)
      expect(a_request(:get, document_url)).not_to have_been_made
    end

    it 'is not fetched when the host also resolves to loopback' do
      allow(Oauth::ClientMetadataFetcher).to receive(:resolve).and_return(['93.184.216.34', '::1'])
      get '/oauth/authorize', params: params
      expect(response.body).to include('not a public address')
    end
  end
end
