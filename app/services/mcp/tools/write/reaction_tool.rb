# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Shared by create_reaction and update_reaction: reaction fields, and materials saved through
      # Usecases::Reactions::UpdateMaterials as the reaction editor saves them.
      class ReactionTool < WriteTool
        include ReactionSchema

        private

        # @param current [Reaction, nil] the reaction being updated
        # @return [Hash{String => Object}] Reaction attributes for the fields present in +arguments+
        def reaction_attributes(arguments, current = nil)
          attributes = { 'name' => string_at(arguments, 'name') }
          %w[description observation].each do |key|
            text = string_at(arguments, key)
            attributes[key] = quill_delta(text) unless text.nil?
          end
          attributes['status'] = status_at(arguments)
          attributes['temperature'] = temperature_at(arguments, current&.temperature)
          attributes['duration'] = duration_at(arguments)
          attributes['purification'] = purification_at(arguments)
          attributes.compact
        end

        def status_at(arguments)
          status = string_at(arguments, 'status')
          return status if status.blank?

          STATUSES.find { |known| known.casecmp?(status) } ||
            invalid('status', "must be one of: #{STATUSES.join(', ')}")
        end

        # @return [Hash] the reaction's temperature with the given value as the text the UI shows
        def temperature_at(arguments, current)
          raw = value_object_at(arguments, 'temperature')
          return unless raw

          text = temperature_text(raw['value'])
          unit = TEMPERATURE_UNITS[(raw['unit'] || 'C').to_s.delete('° ').downcase]
          invalid('temperature.unit', "must be one of: #{TEMPERATURE_UNITS.values.join(', ')}") unless unit
          return unless text && unit

          { 'data' => [] }.merge(current || {}).merge('userText' => text, 'valueUnit' => unit)
        end

        def temperature_text(value)
          text = number_text(value) if value.is_a?(Numeric) || value.is_a?(String)
          return text if text.to_s.length.between?(1, 30)

          invalid('temperature.value', 'must be a number or a short text such as "20-25"')
        end

        def duration_at(arguments)
          raw = value_object_at(arguments, 'duration')
          return unless raw

          value = number_at(raw, 'value', 'duration', range: 0..)
          unit = DURATION_UNITS[raw['unit'].to_s.downcase.delete('() ').chomp('s').concat('s')]
          return invalid('duration.unit', "must be one of: #{DURATION_UNITS.keys.join(', ')}") unless unit
          return invalid('duration.value', 'is required') if raw['value'].nil?

          "#{number_text(value)} #{unit}" if value
        end

        def value_object_at(arguments, key)
          raw = arguments[key]
          return if raw.nil?
          return invalid(key, 'must be an object with value and unit') unless raw.is_a?(Hash)

          check_keys(raw, %w[value unit], key)
          raw
        end

        def purification_at(arguments)
          raw = arguments['purification']
          return if raw.nil?
          return invalid('purification', 'must be an array') unless raw.is_a?(Array)

          raw.each_with_index.map do |entry, index|
            PURIFICATIONS.find { |known| known.casecmp?(entry.to_s.strip) } ||
              invalid("purification[#{index}]", "must be one of: #{PURIFICATIONS.join(', ')}")
          end
        end

        def number_text(value)
          value.is_a?(Float) && value == value.round ? value.round.to_s : value.to_s.strip
        end

        # @return [Array<Hash>] parsed materials; problems are recorded in #errors
        def parse_materials(arguments, key, max:, has_reference: false)
          materials = raw_materials_at(arguments, key, max).each_with_index.filter_map do |raw, index|
            path = "#{key}[#{index}]"
            raw.is_a?(Hash) ? parse_material(raw, path) : invalid(path, 'must be an object')
          end
          check_reference(materials, key, has_reference)
          materials
        end

        def raw_materials_at(arguments, key, max)
          raw = arguments[key]
          return [] if raw.nil?
          return invalid(key, 'must be an array') || [] unless raw.is_a?(Array)
          return invalid(key, "must have at most #{max} entries") || [] if raw.size > max

          raw
        end

        def parse_material(raw, path)
          check_keys(raw, material_keys, path)
          role = string_at(raw, 'role', path, required: true)
          invalid(key_path(path, 'role'), "must be one of: #{ROLES.keys.join(', ')}") if role && !ROLES.key?(role)
          material = {
            path: path, role: role, name: string_at(raw, 'name', path),
            amount: amount_at(raw, 'amount_value', 'amount_unit', path),
            equivalent: number_at(raw, 'equivalent', path, range: 0..),
            reference: boolean_at(raw, 'reference', path), coefficient: number_at(raw, 'coefficient', path, range: 0..)
          }
          check_material_role(material, raw)
          material.merge(material_source(raw, path))
        end

        def material_keys
          MATERIAL_SCHEMA[:properties].keys
        end

        def check_material_role(material, raw)
          return if EQUIVALENT_ROLES.include?(material[:role])

          %w[equivalent reference].each do |key|
            next if raw[key].nil? || raw[key] == false

            invalid(key_path(material[:path], key), 'only applies to a starting_material or reactant')
          end
        end

        def check_reference(materials, key, has_reference)
          references = materials.count { |material| material[:reference] }
          if references > 1
            invalid(key, 'only one material can be the reference')
          elsif references == 1 && has_reference
            invalid(key, 'the reaction already has a reference material; add this one with reference: false')
          end
        end

        # @return [Hash] { sample: } for an existing sample, { structure: } for a new one, {} when invalid
        def material_source(raw, path)
          sources = {
            'sample_id' => id_at(raw, 'sample_id', path), 'smiles' => string_at(raw, 'smiles', path).presence,
            'molfile' => string_at(raw, 'molfile', path, strip: false).presence
          }.compact
          return invalid(path, 'give exactly one of sample_id, smiles or molfile') || {} unless sources.one?

          key, value = sources.first
          source_for(key, value, raw, path)
        end

        def source_for(key, value, raw, path)
          return { structure: Structure.parse!(key.to_sym => value) } unless key == 'sample_id'
          return invalid(key_path(path, 'name'), 'only applies with smiles or molfile') || {} if raw['name']

          { sample: find_full_detail!(Sample, value) }
        rescue ToolError => e
          invalid(key_path(path, key), e.message) || {}
        end

        # Structures are resolved before any transaction, as the UI resolves them in a request of their own.
        def resolve_molecules!(materials)
          molecules = materials.filter_map { |material| material[:molecule] = material[:structure]&.find_or_create! }
          @new_molecule_ids = molecules.select(&:previously_new_record?).map(&:id)
        end

        # Existing samples the materials are split from, copied, or take their structure from.
        def source_ids(materials)
          materials.flat_map { |material| [material[:sample]&.id, material[:copy_of]&.id] }.compact
        end

        # Starting materials, reactants, solvents and products, in the order the scheme lists them.
        def material_links(reaction)
          types = Stoichiometry::Entries::ROLES.keys
          reaction.reactions_samples.where(type: types).includes(sample: %i[molecule residues]).to_a
                  .sort_by { |link| [types.index(link.type), link.position.to_i] }
        end

        def schedule_pubchem_lookups
          Molecule.schedule_pubchem_lookup_for(@new_molecule_ids)
        end

        # Runs the materials through +usecase+, which saves them onto +reaction+.
        # @return [Array<Sample>] the samples it created
        def add_materials!(reaction, materials, usecase)
          before = reaction.reactions_samples.pluck(:sample_id)
          usecase.new(reaction, MaterialsPayload.new(reaction, materials).to_h, user, nil).execute!
          new_links = reaction.reactions_samples.where.not(sample_id: before).includes(:sample).to_a
          compute_equivalents(new_links, materials)
          new_links.map(&:sample)
        end

        # Equivalents left open are derived from the amounts, as the reaction editor does on drop.
        def compute_equivalents(links, materials)
          materials.select { |material| open_equivalent?(material) }.each do |material|
            type = "Reactions#{material[:role].camelize}Sample"
            links.find { |link| link.type == type && link.position == material[:position] }&.update_equivalent
          end
        end

        def open_equivalent?(material)
          material[:equivalent].nil? && !material[:reference] && EQUIVALENT_ROLES.include?(material[:role])
        end

        # The stored plain-text copies of description and observation are filled in by a background job.
        def reaction_result(reaction, arguments)
          given = { description: arguments['description'], observation: arguments['observation'] }.compact
          Mcp::Serializers.reaction(reaction.reload).merge(given.transform_values(&:strip))
        end
      end
    end
  end
end
