# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # What a JCAMP-DX file says about a spectrum: the header (nucleus, frequency, solvent), the peak list and, for
      # NMR, the integrals and multiplets. Reads the files of the ELN's spectra service (ChemSpectra), where an
      # edited file is a LINK of blocks (the original, the spectrum with integrals and multiplets, the peaks edited
      # in the ELN, the automatically picked peaks), and plain files with a PEAK TABLE or PEAK ASSIGNMENTS record.
      class JcampSpectrum
        MAX_PEAKS = 500
        NUMBER = /[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?/.freeze
        NO_SOLVENT = '- - -'
        # Order of preference when a file holds several peak tables.
        SOURCES = { 'assignments' => 0, 'EDIT_PEAK' => 1, nil => 2, 'AUTO_PEAK' => 3 }.freeze
        SOURCE_NAMES = { 'assignments' => 'assigned', 'EDIT_PEAK' => 'edited', nil => 'peak_table',
                         'AUTO_PEAK' => 'auto' }.freeze

        # @param text [String] the file as UTF-8 text
        # @return [Hash] header fields, peaks (capped), integrals and multiplets; empty parts are left out
        def self.parse(text, max_peaks: MAX_PEAKS)
          new(text, max_peaks).to_h
        end

        def initialize(text, max_peaks)
          @blocks = text.to_s.split(/^##END=.*$/i).map { |chunk| fields_of(chunk) }.reject(&:empty?)
          @max_peaks = max_peaks
        end

        def to_h
          { data_type: data_type, nucleus: nucleus, frequency_mhz: frequency, solvent: solvent,
            x_units: first_field('XUNITS') }.compact.merge(peak_part).merge(nmr_part)
        end

        private

        def fields_of(chunk)
          chunk.scan(/^##([^=\r\n]+)=(.*?)(?=^##|\z)/m).to_h do |key, value|
            [key.upcase.gsub(/[\s_-]/, ''), value.strip]
          end
        end

        def first_field(key)
          @blocks.each do |fields|
            value = fields[key].to_s.sub(/\s*\$\$.*\z/m, '').strip
            return value if value.present?
          end
          nil
        end

        def data_type
          @blocks.filter_map { |fields| fields['DATATYPE'] }
                 .find { |type| type !~ /\ALINK\z|PEAK\s*(TABLE|ASSIGN)/i }
        end

        def nucleus
          first_field('.OBSERVENUCLEUS')&.delete('^')
        end

        def frequency
          first_field('.OBSERVEFREQUENCY')&.to_f&.round(2)
        end

        def solvent
          first_field('.SOLVENTNAME') || begin
            name = first_field('$CSSOLVENTNAME')
            name unless name == NO_SOLVENT
          end
        end

        def peak_part
          tables = peak_tables.sort_by { |table| SOURCES.fetch(table[:category], 9) }
          table = tables.find { |candidate| candidate[:peaks].any? }
          return {} unless table

          peaks = table[:peaks]
          { peak_source: SOURCE_NAMES.fetch(table[:category], 'peak_table'), peaks_total: peaks.size,
            peaks: capped(peaks), peaks_truncated: (true if peaks.size > @max_peaks) }.compact
        end

        # @return [Array<Hash>] category and peaks of each peak table or assignment record
        def peak_tables
          @blocks.filter_map do |fields|
            if fields.key?('PEAKASSIGNMENTS')
              { category: 'assignments', peaks: assigned_peaks(fields['PEAKASSIGNMENTS']) }
            elsif fields.key?('PEAKTABLE')
              { category: fields['$CSCATEGORY'], peaks: table_peaks(fields['PEAKTABLE']) }
            end
          end
        end

        # The most intense peaks when there are too many, in the order of the file.
        def capped(peaks)
          return peaks if peaks.size <= @max_peaks

          kept = peaks.each_index.max_by(@max_peaks) { |index| peaks[index][:y].to_f.abs }
          kept.sort.map { |index| peaks[index] }
        end

        # PEAKTABLE=(XY..XY): "x, y" pairs, one or several per line.
        def table_peaks(body)
          numbers = body.sub(/\A\s*\(XY\.\.XY\)/i, '').sub(/\s*\$\$.*\z/m, '').scan(NUMBER).map(&:to_f)
          numbers.each_slice(2).select { |pair| pair.size == 2 }.map { |x, y| { x: x.round(4), y: y.round(4) } }
        end

        # PEAK ASSIGNMENTS=(XYA): "(x, y, <assignment>)" entries.
        def assigned_peaks(body)
          body.scan(/\(([^()]*)\)/).filter_map do |(entry)|
            x, y, assignment = entry.split(',', 3).map(&:strip)
            next unless x =~ /\A#{NUMBER}\z/o && y =~ /\A#{NUMBER}\z/o

            { x: x.to_f.round(4), y: y.to_f.round(4), assignment: assignment&.delete('<>').presence }.compact
          end
        end

        def nmr_part
          { integrals: integrals, multiplets: multiplets }.compact_blank
        end

        # $OBSERVEDINTEGRALS=(X Y Z): "(xL, xU, relative area, absolute area)".
        def integrals
          entries('$OBSERVEDINTEGRALS').filter_map do |cells|
            numbers = cells.map { |cell| Float(cell, exception: false) }
            next if numbers.size < 3 || numbers.first(3).any?(&:nil?)

            { from: numbers[0].round(4), to: numbers[1].round(4), area: numbers[2].round(3),
              absolute_area: numbers[3]&.round(1) }.compact
          end
        end

        # $OBSERVEDMULTIPLETS: "(index, xL, xU, shift, integral, hydrogens, multiplicity, label, J ...)".
        def multiplets
          entries('$OBSERVEDMULTIPLETS').filter_map do |cells|
            numbers = cells.first(6).map { |cell| Float(cell, exception: false) }
            multiplet(cells, numbers) if numbers.size == 6 && numbers[1..4].none?(&:nil?)
          end
        end

        def multiplet(cells, numbers)
          { label: cells[7].presence, shift: numbers[3].round(4), from: numbers[1].round(4), to: numbers[2].round(4),
            integral: numbers[4].round(3), hydrogens: numbers[5].to_i, multiplicity: cells[6].presence,
            couplings_hz: couplings(cells[8]).presence }.compact
        end

        def couplings(cell)
          cell.to_s.scan(NUMBER).map { |value| value.to_f.round(2) }
        end

        # @return [Array<Array<String>>] the cells of the "(a, b, c)" lines of the first block that has the record
        def entries(key)
          @blocks.each do |fields|
            body = fields[key].to_s.sub(/\A\s*\(X\s*Y\s*Z\)/i, '')
            rows = body.scan(/\(([^()]*)\)/).map { |(row)| row.split(',').map(&:strip) }
            return rows if rows.any?
          end
          []
        end
      end
    end
  end
end
