# frozen_string_literal: true

module Mcp
  # Compact, model-friendly JSON for ELN records returned by MCP tools.
  module Serializers
    module_function

    def collection(collection)
      { id: collection.id, label: collection.label, parent_id: collection.ancestry.to_s.split('/').last&.to_i }
    end

    def molecule(molecule)
      return nil unless molecule

      {
        id: molecule.id,
        iupac_name: molecule.iupac_name,
        sum_formula: molecule.sum_formular,
        molecular_weight: molecule.molecular_weight,
        smiles: molecule.cano_smiles,
        inchikey: molecule.inchikey,
      }
    end

    def sample(sample)
      {
        id: sample.id,
        type: 'sample',
        short_label: sample.short_label,
        name: sample.name,
        external_label: sample.external_label,
        molecule: molecule(sample.molecule),
        target_amount: { value: sample.target_amount_value, unit: sample.target_amount_unit },
        real_amount: { value: sample.real_amount_value, unit: sample.real_amount_unit },
        purity: sample.purity,
        density: sample.density,
        molarity: { value: sample.molarity_value, unit: sample.molarity_unit },
        location: sample.location,
        description: sample.description,
        created_at: sample.created_at&.iso8601,
        updated_at: sample.updated_at&.iso8601,
      }
    end

    def reaction_material(reactions_sample)
      sample(reactions_sample.sample).merge(
        role: reactions_sample.type.to_s.delete_prefix('Reactions').delete_suffix('Sample').underscore,
        equivalent: reactions_sample.equivalent,
        reference: reactions_sample.reference,
        coefficient: reactions_sample.coefficient,
      )
    end

    def reaction(reaction, with_materials: true)
      result = {
        id: reaction.id,
        type: 'reaction',
        short_label: reaction.short_label,
        name: reaction.name,
        status: reaction.status,
        temperature: reaction.temperature,
        duration: reaction.duration,
        description: reaction.plain_text_description,
        observation: reaction.plain_text_observation,
        purification: reaction.purification,
        created_at: reaction.created_at&.iso8601,
        updated_at: reaction.updated_at&.iso8601,
      }
      return result unless with_materials

      materials = reaction.reactions_samples.includes(sample: :molecule).order(:position)
      result.merge(materials: materials.map { |rs| reaction_material(rs) })
    end

    def research_plan(research_plan)
      {
        id: research_plan.id,
        type: 'research_plan',
        name: research_plan.name,
        body: research_plan.body,
        created_at: research_plan.created_at&.iso8601,
        updated_at: research_plan.updated_at&.iso8601,
      }
    end
  end
end
