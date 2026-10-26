# frozen_string_literal: true

module Oauth
  # RFC 9728 protected resource metadata (root and MCP path-suffixed) and RFC 8414 authorization server metadata.
  class MetadataController < ActionController::API
    def protected_resource
      suffix = params[:resource_path]
      return head :not_found if suffix.present? && "/#{suffix}" != Oauth::Metadata::MCP_PATH

      render json: Oauth::Metadata.protected_resource
    end

    def authorization_server
      render json: Oauth::Metadata.authorization_server
    end
  end
end
