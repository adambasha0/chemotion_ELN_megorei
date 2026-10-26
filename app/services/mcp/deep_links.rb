# frozen_string_literal: true

module Mcp
  # Adds a url that opens the element in the ELN to every sample, reaction and research plan in a tool result.
  class DeepLinks
    MODELS = { 'sample' => Sample, 'reaction' => Reaction, 'research_plan' => ResearchPlan }.freeze

    def initialize(user, permissions)
      @user = user
      @permissions = permissions
    end

    # @param result [Hash, Array] a tool result; element hashes carry type/id, or sit in items under element_type
    # @return [Hash, Array] the same object, with url keys added in place
    def decorate(result)
      entries = []
      collect(result, nil, entries)
      return result if entries.empty?

      collection_ids = collection_ids_for(entries)
      entries.each do |type, element|
        collection_id = collection_ids[[type, fetch(element, :id)]]
        store(element, :url, "#{root}/mydb/collection/#{collection_id}/#{type}/#{fetch(element, :id)}") if collection_id
      end
      result
    end

    private

    def collect(node, inherited_type, entries)
      return node.each { |child| collect(child, inherited_type, entries) } if node.is_a?(Array)
      return unless node.is_a?(Hash)

      register(node, known_type(fetch(node, :type)) || inherited_type, entries)
      child_type = known_type(fetch(node, :element_type))
      node.each_value { |child| collect(child, child_type, entries) }
    end

    def register(node, type, entries)
      entries << [type, node] if type && fetch(node, :id).is_a?(Integer)
    end

    def known_type(value)
      value.to_s if MODELS.key?(value.to_s)
    end

    # One collection per element the user may open it in, preferring their own 'All' collection.
    def collection_ids_for(entries)
      allowed = readable_collection_ids
      entries.group_by(&:first).each_with_object({}) do |(type, typed), ids|
        element_ids = typed.map { |(_, element)| fetch(element, :id) }.uniq
        memberships(type, element_ids, allowed).each do |element_id, candidates|
          ids[[type, element_id]] = candidates.include?(all_collection_id) ? all_collection_id : candidates.min
        end
      end
    end

    # @return [Hash{Integer => Array<Integer>}] element id => ids of allowed collections holding it
    def memberships(type, element_ids, allowed)
      MODELS[type].where(id: element_ids).joins(:collections).where(collections: { id: allowed })
                  .pluck(:id, 'collections.id')
                  .group_by(&:first).transform_values { |rows| rows.map(&:last) }
    end

    def readable_collection_ids
      @permissions.readable_collection_ids(Collection.accessible_for(@user).reorder(nil).pluck(:id))
    end

    def all_collection_id
      @all_collection_id ||= Collection.get_all_collection_for_user(@user.id)&.id
    end

    def root
      Rails.application.config.root_url.to_s.chomp('/')
    end

    def fetch(hash, key)
      hash.key?(key) ? hash[key] : hash[key.to_s]
    end

    def store(hash, key, value)
      hash.key?(:id) ? hash[key] = value : hash[key.to_s] = value
    end
  end
end
