# frozen_string_literal: true

require 'roo'

module Import
  class ImportWellplateSpreadsheet
    POSITION_FORMAT = /\A(?<row>[A-Z]{1,2})0*(?<column>[1-9]\d{0,2})\z/.freeze
    # Engines check this before telling users that a sheet may list only some wells.
    LISTED_WELLS = true
    attr_reader :xlsx, :sheet, :error_messages, :wellplate, :molarity_discarded

    def initialize(wellplate_id:, attachment_id:)
      @wellplate = Wellplate.find(wellplate_id)
      @attachment = Attachment.find(attachment_id)
      @file_path = @attachment.abs_path

      @rows = []
      @error_messages = []
      @molarity_discarded = false
      @letters = [*'A'..'Z']
      @position_index = 0
      @sample_index = 1
      @column_of_first_readout = 5
    end

    def process!
      read_file
      check_headers
      check_prefixes
      check_wells
      ActiveRecord::Base.transaction do
        import_data
      end
    end

    private

    def fail!
      raise StandardError, error_messages.join("\n")
    end

    def read_file
      begin
        @xlsx = Roo::Spreadsheet.open(@file_path, extension: :xlsx)
      rescue Zip::Error
        error_messages << "Can not process this type of file, must be '.xlsx'."
        fail!
      end
      @sheet = xlsx.sheet(0)
      @header = sheet.row(1).map(&:to_s).map(&:strip)
      @rows = sheet.parse
    end

    def check_headers
      ['Position', 'Sample', 'External Compound Label/ID', 'Smiles', 'Molarity', '.+_Value', '.+_Unit']
        .each_with_index do |column_header, column_index|
          next if (@header[column_index] =~ /^#{column_header}/i).present?

          error_messages << "'#{column_header}' must be in cell #{@letters[column_index]}1."
        end

      fail! if error_messages.any?
    end

    def value_headers
      @value_headers ||= @header.grep(/^.+_Value/)
    end

    def value_prefixes
      @value_prefixes ||= value_headers.map { |e| e.delete_suffix('_Value') }
    end

    def unit_headers
      @unit_headers ||= @header.grep(/^.+_Unit/)
    end

    def unit_prefixes
      @unit_prefixes ||= unit_headers.map { |e| e.delete_suffix('_Unit') }
    end

    def check_prefixes
      prefixes_match = value_prefixes == unit_prefixes
      prefixes_unique = value_headers.uniq == value_headers && unit_headers.uniq == unit_headers
      error_messages << "'_Value 'and '_Unit' prefixes don't match up." unless prefixes_match
      error_messages << 'Prefixes must be unique.' unless prefixes_unique

      fail! if error_messages.any?
    end

    # The sheet lists any subset of the plate's wells, each once; blank rows are skipped.
    def check_wells
      check_size
      @listed_rows = []
      @listed = Set.new
      @rows.each_with_index { |row, index| check_row(row, index + 2) unless row.all?(&:blank?) }
      error_messages << 'The sheet lists no wells.' if @listed_rows.empty? && error_messages.empty?
      check_readout_titles

      fail! if error_messages.any?
    end

    # On an unsized plate every position would be outside the grid.
    def check_size
      return unless @wellplate.width.to_i.zero? || @wellplate.height.to_i.zero?

      error_messages << 'Set the wellplate size before importing data.'
      fail!
    end

    # The plate names its readouts once, so a sheet may rename them only when no well it leaves out holds a value.
    def check_readout_titles
      return if error_messages.any? || value_prefixes == @wellplate.readout_titles

      kept = @wellplate.wells.count { |well| @listed.exclude?([well.position_y, well.position_x]) && values?(well) }
      return if kept.zero?

      error_messages << "The sheet names the readouts #{value_prefixes.join(', ')}, but #{kept} wells it does not " \
                        "list hold values under #{Array(@wellplate.readout_titles).join(', ')}. List those wells " \
                        'too, or use the same readout names.'
    end

    def values?(well)
      Array(well.readouts).any? { |readout| readout.is_a?(Hash) && readout.stringify_keys['value'].present? }
    end

    def check_row(row, line)
      cell = row[@position_index]
      return error_messages << "Row #{line}: the position is empty." if cell.blank?

      row_number, column = parse_position(cell)
      return error_messages << "Row #{line}: '#{cell}' is not a well position." unless row_number

      unless column <= @wellplate.width && row_number <= @wellplate.height
        return error_messages << "Row #{line}: well #{cell} is outside the " \
                                 "#{@wellplate.width} x #{@wellplate.height} plate."
      end

      return error_messages << "Row #{line}: well #{cell} is listed twice." unless @listed.add?([row_number, column])

      @listed_rows << [WellPosition.new(x: column, y: row_number), row]
    end

    # @return [Array(Integer, Integer), nil] row and column of e.g. A01, A1 or AA0003 (rows A..Z, then AA..)
    def parse_position(cell)
      match = POSITION_FORMAT.match(cell.to_s.strip.upcase)
      return unless match

      row_number = match[:row].chars.reduce(0) { |number, letter| (number * 26) + letter.ord - 'A'.ord + 1 }
      [row_number, match[:column].to_i]
    end

    def import_data
      @listed_rows.each do |position, row|
        well = Well.find_or_create_by!(wellplate_id: @wellplate.id, position_x: position.x, position_y: position.y)

        well.update!(readouts: build_readouts_from_row_data(row))
        # Only override molarity/density when a real molarity was supplied;
        # a blank or 0 cell must not wipe an existing sample's density.
        molarity_value = row[4].to_f
        next unless molarity_value.positive?

        if well.sample
          well.sample.update!(molarity_value: molarity_value, density: 0)
        else
          @molarity_discarded = true
        end
      end

      @wellplate.update!(readout_titles: value_prefixes)
    end

    def build_readouts_from_row_data(row_data)
      row_data[@column_of_first_readout..]
        .each_slice(2)
        .map { |value, unit| { value: value, unit: unit } }
    end
  end
end
