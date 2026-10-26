# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # UpdateMaterials takes its payload as the complete material list and destroys every sample left out of it.
      # This variant only adds, so the reaction's existing materials stay exactly as they are.
      class AppendMaterials < Usecases::Reactions::UpdateMaterials
        private

        def destroy_unused_samples(_modified_sample_ids); end

        def destroy_unused_sbmm_samples(_modified_sbmm_ids); end
      end
    end
  end
end
