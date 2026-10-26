# frozen_string_literal: true

# Trigram indexes for the MCP search_text tool. Each index covers the case- and accent-folded value, the
# same expression as Mcp::Tools::Read::TextFold.sql, so LIKE '%word%' on that expression uses it.
class AddTextSearchTrigramIndexes < ActiveRecord::Migration[6.1]
  disable_ddl_transaction!

  GROUPS = {
    'a' => 'àáâãäåāăą', 'c' => 'çćč', 'd' => 'ď', 'e' => 'èéêëēěę', 'g' => 'ğ', 'i' => 'ìíîïīı',
    'l' => 'ł', 'n' => 'ñńň', 'o' => 'òóôõöøōő', 'r' => 'ř', 's' => 'śşšß', 't' => 'ť',
    'u' => 'ùúûüūůű', 'y' => 'ýÿ', 'z' => 'źżž'
  }.freeze

  INDEXES = {
    'index_samples_on_name_fold_trgm' => ['samples', 'samples.name'],
    'index_samples_on_description_fold_trgm' => ['samples', 'samples.description'],
    'index_samples_on_external_label_fold_trgm' => ['samples', 'samples.external_label'],
    'index_samples_on_location_fold_trgm' => ['samples', 'samples.location'],
    'index_reactions_on_name_fold_trgm' => ['reactions', 'reactions.name'],
    'index_reactions_on_description_fold_trgm' => ['reactions', 'reactions.description'],
    'index_reactions_on_observation_fold_trgm' => ['reactions', 'reactions.observation'],
    'index_reactions_on_conditions_fold_trgm' => ['reactions', 'reactions.conditions'],
    'index_research_plans_on_name_fold_trgm' => ['research_plans', 'research_plans.name'],
    'index_research_plans_on_body_fold_trgm' => ['research_plans', '(research_plans.body::text)'],
    'index_containers_on_name_fold_trgm' => ['containers', 'containers.name'],
    'index_containers_on_description_fold_trgm' => ['containers', 'containers.description'],
    'index_containers_on_content_fold_trgm' => ['containers', "(containers.extended_metadata -> 'content')"],
  }.freeze

  def up
    INDEXES.each do |name, (table, column)|
      execute "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{name} ON #{table} USING gin (#{fold(column)} gin_trgm_ops)"
    end
  end

  def down
    INDEXES.each_key { |name| execute "DROP INDEX CONCURRENTLY IF EXISTS #{name}" }
  end

  private

  def fold(column)
    from = GROUPS.values.join
    to = GROUPS.flat_map { |base, chars| [base] * chars.length }.join
    "translate(lower(COALESCE(#{column}, '')), '#{from}', '#{to}')"
  end
end
