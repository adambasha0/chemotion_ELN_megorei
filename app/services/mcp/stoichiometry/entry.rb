# frozen_string_literal: true

module Mcp
  module Stoichiometry
    # One material of a calculation. +material+ is nil when the ELN computes its amounts in a way this port does not
    # cover, and +unsupported+ says why. +equivalent+ is set when the amount is to follow from it.
    Entry = Struct.new(:label, :role, :reference, :material, :equivalent, :unsupported, :info, keyword_init: true) do
      def product?
        role == 'product'
      end
    end
  end
end
