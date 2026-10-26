# frozen_string_literal: true

Rails.application.config.middleware.insert_before 0, Rack::Cors do
  allow do
    origins '*'
    resource '/api/v1/public/*', headers: :any, methods: %i[get post options]
    # OAuth discovery, registration and token endpoints for browser-based MCP clients; no cookies involved.
    resource '/.well-known/oauth-*', headers: :any, methods: %i[get options]
    resource '/oauth/token', headers: :any, methods: %i[post options]
    resource '/oauth/revoke', headers: :any, methods: %i[post options]
    resource '/oauth/register', headers: :any, methods: %i[post options]
  end

  if Rails.env.development?
    allow do
      # Allow requests from Storybook (default port 6006)
      origins 'http://localhost:6006'
      resource '/assets/*',
               headers: :any,
               methods: %i[get options]
    end
  end
end
