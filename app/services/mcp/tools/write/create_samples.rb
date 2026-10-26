# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Cf. Chemotion::SampleAPI 'Create a sample', whose steps #create_sample! follows.
      class CreateSamples < WriteTool
        MAX_SAMPLES = 100
        STRUCTURE_FIELDS = {
          smiles: { type: 'string', description: 'Structure as SMILES, e.g. CCO for ethanol' },
          molfile: { type: 'string', description: 'Structure as an MDL molfile (V2000 or V3000), instead of smiles' },
          decoupled: {
            type: 'boolean',
            description: 'true for a sample without a structure (no smiles or molfile), e.g. an unknown mixture',
          },
        }.freeze

        tool 'create_samples',
             description: <<~TEXT.squish,
               Create 1 to #{MAX_SAMPLES} samples in one collection of the user's ELN, all or nothing in one transaction.
               This writes real lab records: each sample gets a short label (e.g. AB-12), its molecule and an empty
               analyses section, and is added to the collection and to the "All" collection. Give each sample a
               structure as smiles (preferred) or molfile; a sample with neither needs decoupled: true. Amounts take a
               unit (#{AMOUNT_UNITS.keys.join(', ')}) and are stored in g, l or mol; purity is a fraction (0.98 = 98 %),
               density g/mL, molarity mol/L. Call first with dry_run: true to validate every entry (including the
               structures) and preview the result without writing anything; on any invalid entry nothing is written
               and every problem is listed.
             TEXT
             input_schema: {
               properties: {
                 collection_id: { type: 'integer', description: 'Collection to create the samples in' },
                 samples: {
                   type: 'array',
                   minItems: 1,
                   maxItems: MAX_SAMPLES,
                   items: {
                     type: 'object',
                     properties: SAMPLE_FIELDS.merge(STRUCTURE_FIELDS),
                     additionalProperties: false,
                   },
                 },
                 dry_run: { type: 'boolean', default: false, description: 'Validate and preview only; writes nothing' },
               },
               required: %w[collection_id samples],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          collection_id = id_at(arguments, 'collection_id', required: true)
          dry_run = boolean_at(arguments, 'dry_run')
          entries = parse_samples(array_at(arguments, 'samples', max: MAX_SAMPLES))
          raise_if_invalid!

          collection = writable_collection!(collection_id)
          return preview(collection, entries) if dry_run

          samples = create!(collection, entries)
          samples.each { |sample| changed!(sample, :created) }
          {
            created: samples.size,
            collection: Mcp::Serializers.collection(collection),
            samples: samples.map { |sample| compact(sample) },
          }
        end

        private

        def parse_samples(raw_samples)
          Array(raw_samples).each_with_index.map do |raw, index|
            path = "samples[#{index}]"
            next invalid(path, 'must be an object') unless raw.is_a?(Hash)

            check_keys(raw, SAMPLE_FIELDS.keys + STRUCTURE_FIELDS.keys, path)
            { attributes: sample_attributes(raw, path), structure: parse_structure(raw, path) }
          end
        end

        # @return [Structure, nil] nil for a decoupled sample, or for an invalid entry (recorded in #errors)
        def parse_structure(raw, path)
          given = {
            'smiles' => string_at(raw, 'smiles', path), 'molfile' => string_at(raw, 'molfile', path, strip: false)
          }.compact_blank
          return decoupled_structure(given, path) if boolean_at(raw, 'decoupled', path)
          return invalid(path, 'smiles or molfile is required (or decoupled: true for no structure)') if given.empty?
          return invalid(path, 'give smiles or molfile, not both') if given.size > 1

          key, value = given.first
          parse_structure_value(key, value, path)
        end

        def decoupled_structure(given, path)
          invalid(path, 'a decoupled sample takes no smiles or molfile') if given.any?
        end

        def parse_structure_value(key, value, path)
          Structure.parse!(key.to_sym => value)
        rescue ToolError => e
          invalid(key_path(path, key), e.message)
        end

        def preview(collection, entries)
          {
            dry_run: true,
            would_create: entries.size,
            collection: Mcp::Serializers.collection(collection),
            samples: entries.map { |entry| preview_entry(entry) },
          }
        end

        def preview_entry(entry)
          structure = entry[:structure]
          molecule = structure && {
            sum_formula: structure.formula, molecular_weight: structure.molecular_weight,
            smiles: structure.canonical_smiles, inchikey: structure.inchikey,
            already_in_database: structure.existing_molecule.present?
          }
          entry[:attributes].merge('decoupled' => structure.nil?, 'molecule' => molecule).compact
        end

        def create!(collection, entries)
          # Resolved before the transaction, as the UI resolves a structure in its own request before saving.
          molecules = entries.map { |entry| entry[:structure]&.find_or_create! || Molecule.find_or_create_dummy }
          samples = ActiveRecord::Base.transaction do
            entries.zip(molecules).map { |entry, molecule| create_sample!(collection, entry, molecule) }
          end
          schedule_pubchem_lookups(molecules)
          samples
        end

        def schedule_pubchem_lookups(molecules)
          created = molecules.select { |molecule| molecule.previously_new_record? && molecule.inchikey != 'DUMMY' }
          Molecule.schedule_pubchem_lookup_for(created.map(&:id))
        end

        def create_sample!(collection, entry, molecule)
          sample = Sample.new(
            { 'metrics' => DEFAULT_METRICS }.merge(entry[:attributes]).merge(
              'molecule_id' => molecule.id, 'molfile' => molecule.molfile, 'decoupled' => entry[:structure].nil?,
              'stereo' => Sample::STEREO_DEF.dup, 'solvent' => [], 'created_by' => user.id
            ),
          )
          sample.collections = [collection, all_collection_for(collection)].compact.uniq
          sample.container = new_root_container!
          sample.update_inventory_label(nil, collection.id)
          sample.save!
          sample
        end

        def compact(sample)
          Mcp::Serializers.sample(sample)
                          .slice(:id, :type, :short_label, :name, :external_label, :molecule, :target_amount)
        end
      end
    end
  end
end
