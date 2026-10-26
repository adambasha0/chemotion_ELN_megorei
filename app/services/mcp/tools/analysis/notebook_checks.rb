# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # The checks of CheckEntries. To add one, add a row to CHECKS and a method that returns the messages found for
      # one element (an empty array when it is fine).
      class NotebookChecks
        # Statuses of finished work; the UI offers Planned, Running, Done, Analyses Pending, Successful, Not Successful.
        DONE = %w[Done Successful].freeze
        STARTERS = %w[starting_material reactant].freeze
        MAX_EQUIVALENT = 50
        # CHMO terms of NMR and mass spectrometry as the ELN writes them in the analysis kind.
        CHARACTERISING = /\bNMR\b|nuclear magnetic|mass spectro|\b[A-Za-z]*MS\b/i.freeze

        Check = Struct.new(:type, :severity, :method_name)
        CHECKS = {
          'yield_missing' => Check.new('reaction', 'warning', :yield_missing),
          'yield_over_100' => Check.new('reaction', 'warning', :yield_too_high),
          'product_not_characterised' => Check.new('reaction', 'warning', :product_not_characterised),
          'analysis_unconfirmed' => Check.new('reaction', 'info', :analysis_unconfirmed),
          'stale_reaction' => Check.new('reaction', 'warning', :stale_reaction),
          'amount_missing' => Check.new('reaction', 'warning', :amount_missing),
          'equivalents_odd' => Check.new('reaction', 'warning', :equivalents_odd),
          'description_empty' => Check.new('reaction', 'info', :description_empty),
          'structure_missing' => Check.new('sample', 'warning', :structure_missing),
        }.freeze
        SEVERITIES = %w[warning info].freeze

        # @param materials [ReactionMaterials] of the reactions to check, built without analyses
        # @param analyses [Hash{Integer => Array<Hash>}] product sample id => { kind:, status: } of its analyses
        # @param stale_days [Hash{String => Integer}] days without update per status
        def initialize(materials:, analyses:, stale_days:, now: Time.current)
          @materials = materials
          @analyses = analyses
          @stale_days = stale_days
          @now = now
        end

        def self.types_of(names)
          names.map { |name| CHECKS.fetch(name).type }.uniq
        end

        # @return [Array<String>] one message per problem found by check +name+ in +element+
        def run(name, element)
          public_send(CHECKS.fetch(name).method_name, element)
        end

        def yield_missing(reaction)
          return [] unless done?(reaction) && @materials.yield_expected?(reaction.id)
          return ['no product is entered'] if products(reaction).empty? && @materials.of(reaction.id).any?

          real_products(reaction).filter_map { |product| yield_gap(product) }
        end

        def yield_too_high(reaction)
          return [] unless @materials.yield_expected?(reaction.id)

          products(reaction).filter_map do |product|
            uncapped = @materials.yield_of(product).last
            "product #{label(product.sample)} has a yield of #{uncapped} %" if uncapped
          end
        end

        def yield_gap(product)
          sample = product.sample
          if @materials.yield_of(product).first.nil?
            "product #{label(sample)} has no yield"
          elsif !isolated?(sample)
            "product #{label(sample)} has no isolated amount"
          end
        end

        def product_not_characterised(reaction)
          return [] unless done?(reaction)

          real_products(reaction).filter_map do |product|
            kinds = analyses_of(product.sample_id).pluck(:kind)
            if kinds.empty?
              "product #{label(product.sample)} has no analysis"
            elsif kinds.none? { |kind| kind.to_s.match?(CHARACTERISING) }
              "product #{label(product.sample)} has no NMR or mass spectrometry analysis"
            end
          end
        end

        def analysis_unconfirmed(reaction)
          return [] unless done?(reaction)

          products(reaction).filter_map do |product|
            count = analyses_of(product.sample_id).count { |analysis| analysis[:status] == 'Unconfirmed' }
            "product #{label(product.sample)} has #{count} unconfirmed analysis(es)" if count.positive?
          end
        end

        def stale_reaction(reaction)
          days = @stale_days[reaction.status]
          return [] unless days && reaction.updated_at < @now - days.days

          ["#{reaction.status} and not updated for #{((@now - reaction.updated_at) / 1.day).floor} days"]
        end

        def amount_missing(reaction)
          starters(reaction).filter_map do |item|
            "#{@materials.role(item).tr('_', ' ')} #{label(item.sample)} has no amount" unless amount?(item.sample)
          end
        end

        def equivalents_odd(reaction)
          items = starters(reaction)
          return [] if items.empty?

          messages = items.filter_map { |item| equivalent_gap(item) }
          messages << 'no reference material is set' if items.none?(&:reference)
          messages
        end

        def equivalent_gap(item)
          equivalent = item.equivalent
          return if equivalent.nil? || equivalent.nan? || (equivalent.positive? && equivalent <= MAX_EQUIVALENT)

          "#{label(item.sample)} has #{equivalent.round(3)} equivalents"
        end

        def description_empty(reaction)
          return [] unless done?(reaction)
          return [] if text?(reaction.description) || text?(reaction.observation)

          ['description and observation are empty']
        end

        # Decoupled samples have no structure by design; the ELN gives other structureless samples the DUMMY molecule.
        def structure_missing(sample)
          return [] if sample.decoupled

          molecule = sample.molecule
          molecule.nil? || molecule.inchikey == 'DUMMY' ? ['the sample has no molecular structure'] : []
        end

        private

        def done?(reaction)
          DONE.include?(reaction.status)
        end

        def products(reaction)
          @materials.products(reaction.id)
        end

        # Gas and decoupled products carry no yield, so they are not expected to have one.
        def real_products(reaction)
          products(reaction).reject { |product| product.sample.decoupled || product.gas_type == 'gas' }
        end

        def starters(reaction)
          @materials.of(reaction.id).select { |item| STARTERS.include?(@materials.role(item)) }
        end

        def analyses_of(sample_id)
          @analyses.fetch(sample_id, [])
        end

        def isolated?(sample)
          sample.real_amount_value.to_f.positive?
        end

        def amount?(sample)
          @materials.amount(sample).present?
        end

        def label(sample)
          sample.short_label.presence || "##{sample.id}"
        end

        def text?(quill)
          Array(quill.to_h['ops']).any? { |op| op['insert'].is_a?(String) && op['insert'].strip.present? }
        end
      end
    end
  end
end
