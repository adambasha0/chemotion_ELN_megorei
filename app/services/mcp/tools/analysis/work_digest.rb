# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # The lists of SummarizeWork: reactions, research plans, other samples and open items, each capped.
      class WorkDigest
        LIST_CAP = 50
        REACTION_CAP = 500
        UNFINISHED = %w[Planned Running].freeze
        # Products of these reactions are not expected to have a yield or analyses.
        NO_OUTCOME = (UNFINISHED + ['Not Successful']).freeze
        NO_AMOUNT = 'COALESCE(samples.target_amount_value, 0) = 0 AND COALESCE(samples.real_amount_value, 0) = 0'

        # @param reactions [Array<Reaction>] the touched reactions, at most REACTION_CAP, latest first
        # @param visible [Set<Integer>] reactions whose materials may be shown
        def initialize(reactions, visible:, window:, owners: false)
          @reactions = reactions
          @visible = visible
          @window = window
          @owners = owners
          @materials = ReactionMaterials.new(visible.to_a)
          @truncated = {}
        end

        # @param touched [Hash{String => ActiveRecord::Relation}] element type => elements touched in the window
        def lists(touched)
          other_samples = touched['sample'].where.not(id: product_sample_ids(touched['reaction']))
          plans = latest_first(touched['research_plan'].includes(:creator))
          samples = latest_first(other_samples.includes(:molecule, :molecule_name, :creator))
          {
            reactions: capped(:reactions, @reactions, touched['reaction'].count) { |reaction| reaction_item(reaction) },
            research_plans: capped(:research_plans, plans) { |plan| plan_item(plan) },
            samples: capped(:samples, samples) { |sample| sample_item(sample) },
            open_items: open_items(other_samples),
          }.merge(truncated: @truncated)
        end

        private

        def product_sample_ids(reactions)
          ReactionsProductSample.where(reaction_id: reactions.select(:id)).select(:sample_id)
        end

        def latest_first(scope)
          scope.order(updated_at: :desc, id: :desc)
        end

        # @param items [ActiveRecord::Relation, Array]
        def capped(key, items, total = nil, &block)
          total ||= items.is_a?(Array) ? items.size : items.count
          @truncated[key] = total if total > LIST_CAP
          items.first(LIST_CAP).map(&block)
        end

        # The creator's name, when the digest covers other people's work too.
        def owner_of(record)
          @owners ? { owner: record.creator&.name } : {}
        end

        def activity(record)
          created = record.created_at.to_date
          updated = record.updated_at.to_date
          {
            activity: @window.cover?(record.created_at) ? 'created' : 'updated',
            created: created.iso8601, updated: (updated.iso8601 if updated != created)
          }
        end

        def reaction_item(reaction)
          item = { id: reaction.id, short_label: reaction.short_label, name: reaction.name, status: reaction.status }
                 .merge(activity(reaction), ReactionMaterials.conditions(reaction), owner_of(reaction))
          return item.merge(materials_withheld: true) unless @visible.include?(reaction.id)

          item.merge(reaction_materials(reaction))
        end

        def reaction_materials(reaction)
          entries = @materials.entries(reaction.id)
          {
            starting_materials: entries[:materials].select { |entry| entry[:role] == 'starting_material' }.pluck(:name),
            solvents: entries[:solvents].pluck(:name).presence || [reaction.solvent.presence].compact,
            products: entries[:products].map { |product| product.except(:smiles) },
          }
        end

        def plan_item(plan)
          { id: plan.id, short_label: plan.short_label, name: plan.name }.merge(activity(plan), owner_of(plan))
        end

        def sample_item(sample)
          { id: sample.id, short_label: sample.short_label, name: @materials.name(sample),
            amount: @materials.amount(sample) }.merge(activity(sample), owner_of(sample))
        end

        def open_items(other_samples)
          products = finished_products
          {
            reactions_without_status: open_list(:reactions_without_status, @reactions.select { |r| r.status.blank? }),
            reactions_planned_or_running: open_list(:reactions_planned_or_running,
                                                    @reactions.select { |r| UNFINISHED.include?(r.status) }),
            products_without_analysis: open_list(:products_without_analysis,
                                                 products.select { |p| @materials.analyses(p.sample_id).empty? }),
            products_without_yield: open_list(:products_without_yield, products.select { |p| yield_missing?(p) }),
            samples_without_amount: open_list(:samples_without_amount, without_amount(other_samples)),
          }
        end

        def yield_missing?(product)
          @materials.yield_expected?(product.reaction_id) && !@materials.yield_of(product).first.to_f.positive?
        end

        def finished_products
          @reactions.select { |reaction| @visible.include?(reaction.id) && NO_OUTCOME.exclude?(reaction.status) }
                    .flat_map { |reaction| @materials.products(reaction.id) }
        end

        def without_amount(samples)
          latest_first(samples.where(NO_AMOUNT))
        end

        def open_list(key, items)
          capped(:"open_items.#{key}", items) do |item|
            case item
            when Reaction then { id: item.id, short_label: item.short_label, status: item.status }
            when ReactionsSample
              { sample_id: item.sample_id, short_label: item.sample.short_label, reaction_id: item.reaction_id }
            else { id: item.id, short_label: item.short_label }
            end
          end
        end
      end
    end
  end
end
