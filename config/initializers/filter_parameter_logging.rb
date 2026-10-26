# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
Rails.application.config.filter_parameters += [:password]
# OAuth codes, verifiers and tokens (cf. Oauth::TokensController), matched exactly.
Rails.application.config.filter_parameters +=
  [/\A(code|code_verifier|refresh_token|access_token|token|client_secret)\z/]
