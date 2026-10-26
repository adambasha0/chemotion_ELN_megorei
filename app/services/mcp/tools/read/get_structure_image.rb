# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class GetStructureImage < ReadTool
        IMAGE_TYPES = %w[sample molecule reaction].freeze
        DEFAULT_SIZE = 400
        MIN_SIZE = 32
        MAX_SIZE = 1200
        SAFE_FILE_NAME = /\A[\w.-]+\z/.freeze

        tool 'get_structure_image',
             description: <<~TEXT.squish,
               Get the stored structure drawing of a sample (default), molecule or reaction as a PNG image on a
               white background, the picture the ELN shows. Use it when the user wants to see or import the
               structure or reaction scheme; use get_sample or get_reaction for the data (SMILES, formula,
               amounts). A sample falls back to its molecule's drawing when it has none of its own. For a
               molecule, pass a molecule id from get_sample, and it is only returned if one of your readable
               samples uses it. Fails when nothing is stored, or when the element is not readable or is shared
               with a restricted detail level.
             TEXT
             input_schema: {
               properties: {
                 element_type: { type: 'string', enum: IMAGE_TYPES, default: 'sample' },
                 id: { type: 'integer', description: 'Sample, molecule or reaction id' },
                 size: { type: 'integer', minimum: MIN_SIZE, maximum: MAX_SIZE, default: DEFAULT_SIZE,
                         description: 'Longest edge in pixels' },
               },
               required: %w[id],
             },
             read_only: true

        def call(arguments)
          type = arguments['element_type'] || 'sample'
          raise ToolError, "element_type must be one of: #{IMAGE_TYPES.join(', ')}" unless IMAGE_TYPES.include?(type)

          id = id_arg!(arguments)
          size = [integer_arg(arguments, 'size', default: DEFAULT_SIZE, min: MIN_SIZE), MAX_SIZE].min
          details, source, path = send("locate_#{type}", id)
          raise ToolError, "#{type.capitalize} #{id} has no stored structure image" unless path

          png = SvgPng.render(path.binread.force_encoding(Encoding::UTF_8).scrub, size)
          Mcp::ToolOutput.image(png, prune(details.merge(element_type: type, id: id, source: source)))
        end

        private

        def locate_sample(id)
          sample = find_readable!(Sample, id)
          full_detail_levels!(sample)
          source, path = sample_file(sample)
          [{ short_label: sample.short_label, name: sample.name, smiles: sample.molecule&.cano_smiles }, source, path]
        end

        def locate_reaction(id)
          reaction = find_readable!(Reaction, id)
          levels = full_detail_levels!(reaction)
          if levels[Sample] < FULL_DETAIL
            raise ToolError, "Reaction #{id} shows its materials, whose sample detail level is restricted"
          end

          [{ short_label: reaction.short_label, name: reaction.name }, 'reaction_svg',
           stored_file('reactions', reaction.reaction_svg_file)]
        end

        # A molecule is shown only when a sample the user may read at full detail uses it.
        def locate_molecule(id)
          molecule = Molecule.find_by(id: id)
          readable = molecule && elements_in('sample', full_detail_collection_ids('sample')).exists?(molecule_id: id)
          raise ToolError, "Molecule #{id} not found or not readable" unless readable

          [{ name: molecule.iupac_name, smiles: molecule.cano_smiles }, 'molecule_svg',
           stored_file('molecules', molecule.molecule_svg_file)]
        end

        # Cf. Sample#get_svg_path: a polymer sample never shows the backbone molecule's drawing.
        def sample_file(sample)
          own = stored_file('samples', sample.sample_svg_file)
          return ['sample_svg', own] if own
          return [nil, nil] if sample.molecule&.is_partial && sample.molfile.present?

          ['molecule_svg', stored_file('molecules', sample.molecule&.molecule_svg_file)]
        end

        # @return [Pathname, nil] the file under public/images/<directory>, if the name is a plain file name
        def stored_file(directory, file_name)
          return unless file_name.to_s.match?(SAFE_FILE_NAME)

          path = Rails.public_path.join('images', directory, file_name)
          path if path.file?
        end
      end
    end
  end
end
