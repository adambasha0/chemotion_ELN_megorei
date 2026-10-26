# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Base of the write tools. Arguments are checked in full before anything is written, and every problem is
      # reported in one error, so a call either passes as a whole or writes nothing.
      class WriteTool < Mcp::Tool
        include SideEffects

        # Accepted unit => [unit the ELN stores, factor to it, metrics prefix the UI displays it with].
        # Cf. metPref in app/javascript/src/utilities/metricPrefix.js.
        AMOUNT_UNITS = {
          'g' => ['g', 1, 'n'], 'mg' => ['g', Rational(1, 1_000), 'm'], 'ug' => ['g', Rational(1, 1_000_000), 'u'],
          'kg' => ['g', 1_000, 'k'],
          'l' => ['l', 1, 'n'], 'ml' => ['l', Rational(1, 1_000), 'm'], 'ul' => ['l', Rational(1, 1_000_000), 'u'],
          'mol' => ['mol', 1, 'n'], 'mmol' => ['mol', Rational(1, 1_000), 'm'],
          'umol' => ['mol', Rational(1, 1_000_000), 'u']
        }.freeze
        AMOUNT_UNIT_SCHEMA = { type: 'string', enum: AMOUNT_UNITS.keys }.freeze
        # Index of each stored unit's display prefix in Sample#metrics.
        METRICS_INDEX = { 'g' => 0, 'l' => 1, 'mol' => 2 }.freeze
        DEFAULT_METRICS = 'mmmm'
        FULL_DETAIL = Collection::OWNER_LEVEL

        SAMPLE_TEXT_FIELDS = %w[name external_label location description].freeze
        SAMPLE_FIELDS = {
          name: { type: 'string', description: 'Sample name' },
          external_label: { type: 'string', description: 'External label, e.g. a supplier or notebook code' },
          target_amount_value: { type: 'number', minimum: 0, description: 'Planned amount, in target_amount_unit' },
          target_amount_unit: AMOUNT_UNIT_SCHEMA,
          purity: { type: 'number', minimum: 0, maximum: 1, description: 'Purity as a fraction: 0.98 means 98 %' },
          density: { type: 'number', minimum: 0, description: 'Density in g/mL' },
          molarity_value: { type: 'number', minimum: 0, description: 'Molarity in mol/L' },
          location: { type: 'string', description: 'Storage location' },
          description: { type: 'string', description: 'Free-text description' },
        }.freeze

        Amount = Struct.new(:value, :unit, :prefix)

        # Display prefixes follow the units the amounts were given in, as when a user picks them in the UI.
        def self.metrics_with(amounts, metrics = DEFAULT_METRICS)
          metrics = metrics.to_s.ljust(DEFAULT_METRICS.size, 'm')
          amounts.compact.each { |amount| metrics[METRICS_INDEX.fetch(amount.unit)] = amount.prefix }
          metrics
        end

        # The empty analyses tree the UI sends with a new element. Cf. Container.init in models/Container.js.
        def self.ui_root_container
          node = { is_new: true, name: 'new', description: '', extended_metadata: { report: true }, attachments: [] }
          node.merge(
            container_type: 'root',
            children: [node.merge(container_type: 'analyses', children: [])],
          ).with_indifferent_access
        end

        private

        def errors
          @errors ||= []
        end

        # Records a problem and returns nil, so parsing carries on and every problem is reported together.
        def invalid(path, message)
          errors << "#{path}: #{message}"
          nil
        end

        def raise_if_invalid!
          return if errors.empty?

          raise ToolError, "Nothing was written. Fix these and call again:\n- #{errors.join("\n- ")}"
        end

        def check_keys(hash, allowed, path = nil)
          allowed = allowed.map(&:to_s)
          (hash.keys.map(&:to_s) - allowed).each do |key|
            invalid(key_path(path, key), "unknown field (allowed: #{allowed.join(', ')})")
          end
        end

        def check_arguments(arguments)
          check_keys(arguments, self.class.input_schema[:properties].keys)
        end

        def key_path(path, key)
          path ? "#{path}.#{key}" : key.to_s
        end

        # @param strip [Boolean] false for a molfile, whose first (title) line may be blank
        def string_at(hash, key, path = nil, required: false, strip: true)
          value = hash[key.to_s]
          return missing(path, key, required) if value.nil?
          return invalid(key_path(path, key), 'must be a string') unless value.is_a?(String)
          return invalid(key_path(path, key), 'must not be blank') if required && value.strip.empty?

          strip ? value.strip : value
        end

        # @param range [Range, nil] allowed values, e.g. 0.. or 0..1
        def number_at(hash, key, path = nil, range: nil)
          value = hash[key.to_s]
          return if value.nil?

          number = to_number(value)
          return invalid(key_path(path, key), 'must be a number') unless number
          return number if range.nil? || range.cover?(number)

          bound = range.end ? "between #{range.begin} and #{range.end}" : ">= #{range.begin}"
          invalid(key_path(path, key), "must be #{bound}")
        end

        def to_number(value)
          number = value.is_a?(Numeric) ? value : Float(value.to_s, exception: false)
          number if number&.to_f&.finite?
        end

        # @return [nil] after recording the problem if the value is required
        def missing(path, key, required)
          invalid(key_path(path, key), 'is required') if required
        end

        def id_at(hash, key, path = nil, required: false)
          value = hash[key.to_s]
          return missing(path, key, required) if value.nil?

          id = Integer(value.to_s, exception: false)
          return id if id&.positive?

          invalid(key_path(path, key), 'must be a positive integer id')
        end

        def boolean_at(hash, key, path = nil)
          value = hash[key.to_s]
          return value if [true, false, nil].include?(value)
          return value == 'true' if %w[true false].include?(value)

          invalid(key_path(path, key), 'must be true or false')
        end

        def array_at(hash, key, path = nil, max:)
          value = hash[key.to_s]
          return invalid(key_path(path, key), 'must be a non-empty array') unless value.is_a?(Array) && value.any?
          return invalid(key_path(path, key), "must have at most #{max} entries") if value.size > max

          value
        end

        # @return [Amount, nil] the amount converted to the unit the ELN stores (g, l or mol)
        def amount_at(hash, value_key, unit_key, path = nil)
          raw_value = hash[value_key.to_s]
          raw_unit = hash[unit_key.to_s]
          return if raw_value.nil? && raw_unit.nil?
          return invalid(key_path(path, value_key), "is required with #{unit_key}") if raw_value.nil?
          return invalid(key_path(path, unit_key), "is required with #{value_key}") if raw_unit.nil?

          value = number_at(hash, value_key, path, range: 0..)
          unit = amount_unit(raw_unit, key_path(path, unit_key))
          Amount.new((value.to_r * unit[1]).to_f, unit[0], unit[2]) if value && unit
        end

        def amount_unit(raw_unit, path)
          AMOUNT_UNITS[raw_unit.to_s.strip.downcase.tr('µμ', 'uu')] ||
            invalid(path, "#{raw_unit.inspect} is not a unit (use one of: #{AMOUNT_UNITS.keys.join(', ')})")
        end

        def metrics_with(amounts, metrics = DEFAULT_METRICS)
          WriteTool.metrics_with(amounts, metrics)
        end

        # @param amount_kinds [Array<String>] which of target/real amount the caller accepts
        # @return [Hash{String => Object}] Sample attributes for the plain fields present in +hash+
        def sample_attributes(hash, path = nil, amount_kinds: %w[target], metrics: DEFAULT_METRICS)
          attributes = SAMPLE_TEXT_FIELDS.index_with { |key| string_at(hash, key, path) }
          attributes['purity'] = number_at(hash, 'purity', path, range: 0..1)
          attributes['density'] = number_at(hash, 'density', path, range: 0..)
          attributes['molarity_value'] = number_at(hash, 'molarity_value', path, range: 0..)
          amounts = amount_kinds.map do |kind|
            amount = amount_at(hash, "#{kind}_amount_value", "#{kind}_amount_unit", path)
            attributes["#{kind}_amount_value"] = amount&.value
            attributes["#{kind}_amount_unit"] = amount&.unit
            amount
          end
          attributes['metrics'] = metrics_with(amounts, metrics) if amounts.any?
          attributes.compact
        end

        # Rich text the way the Quill editor stores it.
        def quill_delta(text)
          { 'ops' => [{ 'insert' => "#{text.chomp}\n" }] }
        end

        # The element is filed in the target collection and in an "All" collection, as the create endpoints do:
        # the owner's when the target is shared by someone else, else the user's own.
        def all_collection_for(collection)
          owner_id = [user.id, *user.group_ids].include?(collection.user_id) ? user.id : collection.user_id
          Collection.get_all_collection_for_user(owner_id)
        end

        def new_root_container!
          Usecases::Containers::UpdateDatamodel.new(user).update_datamodel(WriteTool.ui_root_container)
        end

        # Same message for a missing and an inaccessible record, so ids cannot be probed.
        def find_updatable!(model, id)
          updatable!(model.find_by(id: id) || raise(ToolError))
        rescue ToolError
          raise ToolError, "#{model.model_name.human} #{id} not found or not writable"
        end

        def find_readable!(model, id)
          readable!(model.find_by(id: id) || raise(ToolError))
        rescue ToolError
          raise ToolError, "#{model.model_name.human} #{id} not found or not readable"
        end

        # A reaction whose amounts are read needs the full detail level for the reaction and its samples.
        def find_full_detail_reaction!(id)
          reaction = find_readable!(Reaction, id)
          levels = ElementDetailLevelCalculator.new(user: user, element: reaction).detail_levels
          return reaction if levels[Reaction] >= FULL_DETAIL && levels[Sample] >= FULL_DETAIL

          raise ToolError, "Reaction #{id} is shared with a restricted detail level"
        end

        # A split or copy carries the source's data, so it needs the full detail level, not just read access.
        def find_full_detail!(model, id)
          element = find_readable!(model, id)
          level = ElementDetailLevelCalculator.new(user: user, element: element).detail_levels[model]
          return element if level >= FULL_DETAIL

          raise ToolError, "#{model.model_name.human} #{id} is shared with a restricted detail level"
        end
      end
    end
  end
end
