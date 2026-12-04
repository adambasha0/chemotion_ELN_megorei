# frozen_string_literal: true

# TEMPORARY WORKAROUND for two bugs in the labimotion gem (2.3.4), surfaced by the Rails 7.2 upgrade.
# REMOVE THIS FILE (and spec/initializers/labimotion_rails72_fixes_spec.rb) once a labimotion release
# fixes both upstream. Same pattern as labimotion_elements_wellplate.rb.
#
# (a) lib/labimotion/models/elements_sample.rb declares
#
#       module Labimotion
#         class ElementsSample < ApplicationRecord
#           belongs_to :sample
#
#     without a class_name. Inside the Labimotion namespace Rails resolves that to the module
#     Labimotion::Sample (lib/labimotion/models/sample.rb), not to ::Sample, so every use of
#     the association, and of Labimotion::Element#samples through it, raises
#
#       ArgumentError: The Sample model class for the Labimotion::ElementsSample#sample
#       association is not an ActiveRecord::Base subclass.
#
#     Upstream fix: `belongs_to :sample, class_name: '::Sample'`.
#     `optional: true` for the reason given in labimotion_elements_wellplate.rb: the gem's own
#     declaration already added the presence validator; this must not stack a second one.
#
# (b) lib/labimotion/models/dataset_klass.rb, DatasetKlass.find_by_mode builds
#
#       jsonb_build_object(:id, jsonb_build_object('mode', :mode))
#
#     jsonb_build_object takes VARIADIC "any", so PostgreSQL cannot infer the type of the bound
#     values and raises PG::IndeterminateDatatype ("could not determine data type of parameter").
#     Upstream fix: CAST(:id AS text) (and :mode likewise). The keys of super_class_of are OLS
#     term ids (strings), so text is the type the containment check needs.
#
# to_prepare, because the gem models are loaded late and this must re-apply after a code
# reload in development.
module LabimotionDatasetKlassFindByMode
  def find_by_mode(ols_term_id, mode)
    where(
      "super_class_of @> jsonb_build_object(CAST(:id AS text), jsonb_build_object('mode', CAST(:mode AS text)))",
      id: ols_term_id.to_s,
      mode: mode.to_s,
    )
  end
end

Rails.application.config.to_prepare do
  Labimotion::ElementsSample.belongs_to :sample, class_name: '::Sample', optional: true

  unless Labimotion::DatasetKlass.singleton_class.include?(LabimotionDatasetKlassFindByMode)
    Labimotion::DatasetKlass.singleton_class.prepend(LabimotionDatasetKlassFindByMode)
  end
end
