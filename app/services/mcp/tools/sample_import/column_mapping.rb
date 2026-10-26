# frozen_string_literal: true

module Mcp
  module Tools
    module SampleImport
      # Which source column feeds which sample field. Synonyms follow the ELN import headers (EXP_MAP_ATTR in
      # ReportHelpers, Import::ImportSdf#keys_to_map) plus vendor spellings; case and punctuation are ignored.
      class ColumnMapping
        IGNORE = 'ignore'
        SYNONYMS = {
          'name' => ['sample name', 'name', 'compound name', 'compound', 'chemical name', 'product name',
                     'substance', 'molecule name', 'iupac name'],
          'external_label' => ['sample external label', 'external label', 'label', 'compound id', 'id',
                               'catalog number', 'catalogue number', 'cat no', 'product number', 'vendor id'],
          'smiles' => ['smiles', 'canonical smiles', 'cano smiles', 'isomeric smiles'],
          'molfile' => ['molfile', 'mol file', 'mol block', 'molblock'],
          'cas' => ['cas', 'cas no', 'cas number', 'cas rn', 'casrn', 'cas nr', 'cas registry number'],
          'target_amount' => ['target amount', 'amount', 'quantity', 'qty', 'mass'],
          'target_amount_unit' => ['target unit', 'target amount unit', 'unit', 'amount unit', 'units'],
          'real_amount' => ['real amount'],
          'real_amount_unit' => ['real unit', 'real amount unit'],
          'purity' => %w[purity assay],
          'density' => ['density'],
          'molarity' => ['molarity', 'molarity value', 'concentration', 'conc'],
          'location' => ['location', 'storage location', 'storage', 'position'],
          'description' => %w[description comment comments notes note remarks],
        }.freeze
        FIELDS = SYNONYMS.keys.freeze
        # An SDF record carries its structure in the molfile block, not in a column.
        SDF_FIELDS = (FIELDS - ['molfile']).freeze

        attr_reader :mapping

        # @param columns [Array<String>] the source headers
        # @param overrides [Hash{String => String}, nil] header => field or 'ignore', as given by the caller
        # @param format [String] sdf, csv or xlsx
        # @raise [ToolError] when an override names an unknown header or field, or maps two headers to one field
        def initialize(columns, overrides = nil, format: 'csv')
          @columns = columns
          @fields = format == 'sdf' ? SDF_FIELDS : FIELDS
          @mapping = apply(suggest, overrides || {})
        end

        # @return [String, nil] the header mapped to +field+
        def column_for(field)
          @mapping.key(field)
        end

        def unmapped_columns
          @columns - @mapping.keys
        end

        def self.normalize(header)
          header.to_s.downcase.gsub(/[^[:alnum:]]+/, ' ').strip
        end

        private

        # Per field, the first synonym (in its order of preference) that some header matches.
        def suggest
          normalized = @columns.index_by { |column| self.class.normalize(column) }
          @fields.each_with_object({}) do |field, mapping|
            column = SYNONYMS[field].lazy.map { |synonym| normalized[synonym] }
                                    .find { |match| match && !mapping.key?(match) }
            mapping[column] = field if column
          end
        end

        def apply(suggested, overrides)
          check_overrides(overrides)
          explicit = overrides.reject { |_, field| field.nil? || field == IGNORE }
          kept = suggested.reject { |column, field| overrides.key?(column) || explicit.value?(field) }
          ordered(kept.merge(explicit))
        end

        def check_overrides(overrides)
          raise ToolError, 'column_mapping must be an object: source header => field' unless overrides.is_a?(Hash)

          problems = overrides.filter_map { |column, field| override_problem(column, field) }
          problems += repeated_fields(overrides).map { |field| "#{field} is mapped from more than one column" }
          raise ToolError, "Invalid column_mapping:\n- #{problems.join("\n- ")}" if problems.any?
        end

        def repeated_fields(overrides)
          overrides.values.reject { |field| field.nil? || field == IGNORE }.tally.select { |_, n| n > 1 }.keys
        end

        def override_problem(column, field)
          return "#{column.inspect} is not a column of the file (columns: #{@columns.join(', ')})" unless
            @columns.include?(column)
          return if field.nil? || field == IGNORE || @fields.include?(field)

          "#{column.inspect} => #{field.inspect}: not a field (use one of: #{@fields.join(', ')}, #{IGNORE})"
        end

        def ordered(mapping)
          @columns.each_with_object({}) { |column, result| result[column] = mapping[column] if mapping.key?(column) }
        end
      end
    end
  end
end
