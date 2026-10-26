# frozen_string_literal: true

module Mcp
  module Tools
    # Tools that bring files into analyses and read them back; the bytes travel by signed URL (cf. SignedUrl).
    module Files
      ALL = [RequestUpload, CreateAnalysis, AttachFiles, GetFile].freeze
    end
  end
end
