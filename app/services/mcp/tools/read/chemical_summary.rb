# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Picks the safety-relevant part out of a Chemical#chemical_data entry (Chemicals tab of a sample).
      module ChemicalSummary
        PICTOGRAMS = {
          'GHS01' => 'exploding bomb', 'GHS02' => 'flame', 'GHS03' => 'flame over circle',
          'GHS04' => 'gas cylinder', 'GHS05' => 'corrosion', 'GHS06' => 'skull and crossbones',
          'GHS07' => 'exclamation mark', 'GHS08' => 'health hazard', 'GHS09' => 'environment'
        }.freeze
        STORAGE_KEYS = {
          'storage_temperature' => :temperature, 'host_building' => :building, 'host_room' => :room,
          'host_cabinet' => :cabinet, 'host_group' => :group, 'expiration_date' => :expiration_date,
          'opening_date' => :opening_date, 'status' => :status
        }.freeze
        HAZARD_KEYS = %i[signal_word pictograms hazard_statements precautionary_statements].freeze

        module_function

        # @param data [Array<Hash>, Hash, nil] the chemical_data column
        # @return [Hash] only what is present, with symbol keys
        def summarize(data)
          entry = data.is_a?(Hash) ? data : Array(data).grep(Hash).first || {}
          hazard_part(entry).merge(
            properties: hash_value(entry['extractedProperties']),
            sds_files: sds_files(entry['safetySheetPath']),
            vendors: vendors(entry),
            storage: STORAGE_KEYS.to_h { |key, name| [name, entry[key]] },
          )
        end

        def hazard_part(entry)
          phrases = hash_value(entry['safetyPhrases'])
          extraction = hash_value(entry['aiExtraction'])
          {
            signal_word: phrases['signal_word'] || extraction['signal_word'],
            pictograms: pictograms(phrases['pictograms']),
            hazard_statements: statements(phrases['h_statements']),
            precautionary_statements: statements(phrases['p_statements']),
            mixture_components: mixture(extraction['mixture_components']),
            ai_extraction: { model: extraction['model'], extracted_at: extraction['extracted_at'] },
          }
        end

        def hazard_data?(summary)
          HAZARD_KEYS.any? { |key| summary[key].present? }
        end

        def hash_value(raw)
          raw.is_a?(Hash) ? raw : {}
        end

        def pictograms(codes)
          Array(codes).map { |code| PICTOGRAMS.key?(code) ? "#{code} (#{PICTOGRAMS[code]})" : code.to_s }
        end

        def statements(raw)
          return raw.map(&:to_s) if raw.is_a?(Array)

          hash_value(raw).transform_values { |text| text.to_s.strip }
        end

        def mixture(components)
          Array(components).grep(Hash).map do |component|
            { name: component['name'], cas: component['cas_number'], concentration: component['concentration'] }
          end
        end

        def sds_files(paths)
          Array(paths).flat_map { |item| item.is_a?(Hash) ? item.values : item }.map { |path| File.basename(path.to_s) }
        end

        def vendors(entry)
          entry.select { |key, value| key.to_s.end_with?('ProductInfo') && value.is_a?(Hash) }.values.map do |info|
            { vendor: info['vendor'], product_number: info['productNumber'], sds_link: info['sdsLink'] }
          end
        end
      end
    end
  end
end
