# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Reads factor specifications ({ parameter, material_id }) against a reaction's scheme.
      class Factors
        PARAMETERS = %w[temperature duration equivalents amount volume].freeze
        MAX_FACTORS = 11
        REAGENTS = %w[startingMaterials reactants].freeze
        SCHEMA = {
          type: 'object',
          properties: {
            parameter: {
              type: 'string', enum: PARAMETERS,
              description: 'temperature (°C) or duration (h) of the reaction; equivalents of a starting material or ' \
                           'reactant; amount (mmol) of a starting material or reactant; volume (ml) of a solvent ' \
                           '(amount on a solvent means its volume)'
            },
            material_id: { type: 'integer', description: 'Sample id of the material, for equivalents, amount, volume' },
          },
          required: %w[parameter],
        }.freeze

        def initialize(scheme)
          @scheme = scheme
          @errors = []
        end

        # @param specs [Array<Hash>]
        # @return [Array<Factor>]
        # @raise [ToolError] listing every problem
        def parse!(specs, path = 'factors')
          raise ToolError, "#{path} must be a non-empty array" unless specs.is_a?(Array) && specs.any?
          raise ToolError, "#{path}: at most #{MAX_FACTORS} factors" if specs.size > MAX_FACTORS

          factors = specs.each_with_index.filter_map { |spec, index| factor(spec, "#{path}[#{index}]") }
          check_combinations(factors, path)
          raise ToolError, @errors.join('; ') if @errors.any?

          factors
        end

        private

        def factor(spec, path)
          return invalid(path, 'must be an object with a parameter') unless spec.is_a?(Hash)

          parameter = spec['parameter']
          unless PARAMETERS.include?(parameter)
            return invalid(path,
                           "parameter must be one of: #{PARAMETERS.join(', ')}")
          end
          return condition(spec, parameter, path) if %w[temperature duration].include?(parameter)

          link = material(spec, path)
          link && material_factor(parameter, link, path)
        end

        def condition(spec, parameter, path)
          return invalid(path, "#{parameter} takes no material_id") unless spec['material_id'].nil?

          Factor.new(@scheme, parameter)
        end

        def material(spec, path)
          id = Integer(spec['material_id'].to_s, exception: false)
          return invalid(path, 'material_id is required for this parameter') if id.nil?

          @scheme.link(id) || invalid(path, "sample #{id} is not a material of reaction #{@scheme.reaction.id}")
        end

        def material_factor(parameter, link, path)
          group = @scheme.group(link)
          parameter = 'volume' if parameter == 'amount' && group == 'solvents'
          problem = material_problem(parameter, link, group)
          problem ? invalid(path, problem) : Factor.new(@scheme, parameter, link)
        end

        def material_problem(parameter, link, group)
          name = @scheme.name(link)
          return "#{name} is a product; its amount is a result, not a factor" if group == 'products'
          return volume_problem(parameter, name, group) unless parameter == 'equivalents'
          return "#{name} is a solvent; vary its volume" if group == 'solvents'

          equivalent_problem(link, name)
        end

        def volume_problem(parameter, name, group)
          return if parameter != 'volume' || group == 'solvents'

          "volume applies to solvents; give the amount (mmol) of #{name}"
        end

        def equivalent_problem(link, name)
          return 'the reaction has no reference material, so equivalents cannot be set' if @scheme.reference.nil?

          "#{name} is the reference material; its equivalent is 1 by definition (vary its amount)" if link.reference
        end

        def check_combinations(factors, path)
          factors.group_by(&:key).each do |key, same|
            invalid(path, "#{key} is given #{same.size} times") if same.size > 1
          end
          factors.select(&:link).group_by(&:material_id).each_value { |same| check_material(same, path) }
        end

        def check_material(factors, path)
          return unless factors.map(&:parameter).sort == %w[amount equivalents]

          invalid(path, "#{@scheme.name(factors.first.link)}: give equivalents or amount, not both; one sets the other")
        end

        def invalid(path, message)
          @errors << "#{path}: #{message}"
          nil
        end
      end
    end
  end
end
