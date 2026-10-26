# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Appends a screen's runs to a reaction's variations table, the way the Variations tab adds rows.
      class CreateVariationScreen < Write::WriteTool
        MAX_RUNS = Planner::MAX_RUNS
        RUN_FIELDS = %w[run std replicate point].freeze

        tool 'create_variation_screen',
             description: <<~TEXT.squish,
               Add a screen's runs as rows of a reaction's variations table (the Variations tab), one row per run,
               after the existing rows; existing rows are never removed. Pass the factors and runs that
               design_experiments returned (or your own runs with the same keys). Each row starts from the reaction's
               own amounts and conditions and is then set to the run's values the way the Variations tab computes
               them: an equivalent sets the mass, amount and volume from the reference material; an amount sets the
               mass, volume and equivalent. Product amounts and yields are left empty for the results; the notes
               name the screen and the run. Columns the screen needs are added to existing rows as the tab would add
               them. This changes a real lab record: call with dry_run: true first to preview the rows.
             TEXT
             input_schema: {
               properties: {
                 reaction_id: { type: 'integer' },
                 name: { type: 'string', maxLength: 80, description: 'Screen name for the notes, e.g. "DoE 1"' },
                 factors: { type: 'array', minItems: 1, maxItems: Factors::MAX_FACTORS,
                            items: Factors::SCHEMA.merge(additionalProperties: true) },
                 runs: {
                   type: 'array', minItems: 1, maxItems: MAX_RUNS,
                   items: { type: 'object', additionalProperties: { type: %w[number string] },
                            description: 'run (execution order), optionally std, replicate, point, and a value for ' \
                                         'each factor key in its unit' }
                 },
                 dry_run: { type: 'boolean', default: false, description: 'Preview the rows only; writes nothing' },
               },
               required: %w[reaction_id name factors runs],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          id = id_at(arguments, 'reaction_id', required: true)
          name = string_at(arguments, 'name', required: true)
          dry_run = boolean_at(arguments, 'dry_run')
          runs = array_at(arguments, 'runs', max: MAX_RUNS)
          raise_if_invalid!

          reaction = updatable!(find_full_detail_reaction!(id))
          scheme = screenable_scheme!(reaction)
          factors = Factors.new(scheme).parse!(arguments['factors'])
          runs = parse_runs(runs, factors, name)
          raise_if_invalid!

          warnings = feasibility_warnings(scheme, factors, runs)
          builder, rows = dry_run ? build(reaction, factors, runs) : write!(reaction, factors, runs)
          { dry_run: dry_run || nil }.merge(result(reaction, factors, builder, rows))
                                     .merge(warnings: warnings.presence).compact
        end

        private

        def screenable_scheme!(reaction)
          scheme = Scheme.new(reaction)
          reason = scheme.unsupported
          raise ToolError, "Reaction #{reaction.id} cannot be screened here: #{reason}" if reason

          scheme
        end

        # @return [Array<Hash>] per run: 'values' (factor key => value), 'note', in run order
        def parse_runs(runs, factors, name)
          keys = factors.map(&:key)
          parsed = runs.each_with_index.filter_map do |run, index|
            next invalid("runs[#{index}]", 'must be an object') unless run.is_a?(Hash)

            check_keys(run, RUN_FIELDS + keys, "runs[#{index}]")
            { 'order' => run_number(run, index), 'run' => run, 'values' => run_values(run, factors, index) }
          end
          parsed.sort_by! { |run| run['order'] }
          parsed.each { |run| run['note'] = note(name, run['run'], run['order'], parsed.size) }
        end

        def run_number(run, index)
          Integer(run['run'].to_s, exception: false) || (index + 1)
        end

        def run_values(run, factors, index)
          factors.to_h do |factor|
            path = "runs[#{index}].#{factor.key}"
            value = to_number(run[factor.key])
            next [factor.key, invalid(path, "is required: a number in #{factor.unit}")] if value.nil?

            problem = Feasibility.new(nil).error(factor, value)
            [factor.key, problem ? invalid(path, problem) : value.to_f]
          end
        end

        def note(name, run, order, total)
          parts = ["#{name}: run #{order} of #{total}"]
          parts << "std #{run['std']}" if run['std']
          parts << "replicate #{run['replicate']}" if run['replicate']
          parts << 'center point' if run['point'] == 'center'
          parts.join(', ')
        end

        def feasibility_warnings(scheme, factors, runs)
          feasibility = Feasibility.new(scheme)
          factors.flat_map { |factor| feasibility.warnings(factor, runs.map { |run| run['values'][factor.key] }) }
        end

        def build(reaction, factors, runs)
          builder = VariationRows.new(Scheme.new(reaction), factors)
          rows = builder.build(runs)
          builder.backfill!
          [builder, rows]
        end

        # The row lock keeps a concurrent save from dropping rows, as the whole column is written.
        def write!(reaction, factors, runs)
          reaction.with_lock do
            builder, rows = build(reaction, factors, runs)
            reaction.update!(variations: builder.existing + rows)
            changed!(reaction, :updated)
            ids = rows.pluck('id')
            [builder, reaction.reload.variations.select { |row| ids.include?(row['id']) }]
          end
        end

        def result(reaction, factors, builder, rows)
          {
            reaction: { type: 'reaction', id: reaction.id, short_label: reaction.short_label, name: reaction.name },
            rows_added: rows.size, existing_rows: builder.existing.size,
            columns_added_to_existing_rows: builder.added_columns.presence,
            factors: factors.map { |factor| { key: factor.key, column: factor.column, maps_to: factor.maps_to } },
            rows: rows.map { |row| stored_row(reaction, factors, row) }
          }
        end

        # The row as stored, read back through the factors' columns.
        def stored_row(reaction, factors, row)
          values = factors.to_h { |factor| [factor.key, factor.read(row)&.then { |value| Analysis::Units.round_sig(value) }] }
          { variation_id: row['id'], label: "#{reaction.short_label}-#{row['id']}",
            notes: row.dig('metadata', 'notes') }
            .merge(values)
        end
      end
    end
  end
end
