# frozen_string_literal: true

# == Schema Information
#
# Table name: reactions
#
#  id                     :integer          not null, primary key
#  concentration_mode     :string           default("solvents_only"), not null
#  conditions             :string
#  created_by             :integer
#  dangerous_products     :string           default([]), is an Array
#  deleted_at             :datetime
#  description            :text
#  duration               :string
#  gaseous                :boolean          default(FALSE)
#  lock_reaction_volume   :boolean          default(FALSE), not null
#  name                   :string
#  observation            :text
#  origin                 :jsonb
#  ph_operator            :string           default("="), not null
#  ph_value               :float
#  plain_text_description :text
#  plain_text_observation :text
#  purification           :string           default([]), is an Array
#  reaction_svg_file      :string
#  reaction_type          :string           default("standard"), not null
#  rf_value               :string
#  rinchi_long_key        :text
#  rinchi_short_key       :string
#  rinchi_string          :text
#  rinchi_web_key         :string
#  role                   :string
#  rxno                   :string
#  short_label            :string
#  solvent                :string
#  status                 :string
#  temperature            :jsonb
#  timestamp_start        :string
#  timestamp_stop         :string
#  tlc_description        :text
#  tlc_solvents           :string
#  use_reaction_volume    :boolean          default(FALSE), not null
#  variations             :jsonb
#  vessel_size            :jsonb
#  volume                 :decimal(10, 4)
#  weight_percentage      :boolean          default(FALSE)
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#
# Indexes
#
#  index_reactions_on_deleted_at        (deleted_at)
#  index_reactions_on_rinchi_short_key  (rinchi_short_key)
#  index_reactions_on_rinchi_web_key    (rinchi_web_key)
#  index_reactions_on_role              (role)
#  index_reactions_on_rxno              (rxno)
#
require 'rails_helper'
require Rails.root.join 'spec/concerns/taggable.rb'
require Rails.root.join 'spec/concerns/reaction_rinchi.rb'

RSpec.describe Reaction, type: :model do
  describe 'creation' do
    let(:reaction) { create(:reaction) }

    it 'is possible to create a valid reaction' do
      expect(reaction.valid?).to be(true)
    end
  end

  describe 'after creation' do
    let(:reaction) { create(:reaction) }

    it 'has a CodeLog' do
      expect(reaction.code_log.value).to match(/\d{40}/)
      expect(reaction.code_log.id).to match(
        /^[0-9A-F]{8}-[0-9A-F]{4}-[4][0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$/i
      )
    end
  end

  describe 'short label numbers' do
    let(:user) { create(:person) }

    it 'counts one number per reaction' do
      user.update!(counters: user.counters.merge('reactions' => '4'))
      first = create(:reaction, creator: user)
      second = create(:reaction, creator: user)

      expect([first, second].map { |reaction| reaction.short_label[/\d+\z/].to_i }).to eq([5, 6])
      expect(user.reload.counters['reactions']).to eq('6')
    end

    it 'counts a reaction created with its own label' do
      expect { create(:reaction, creator: user, short_label: 'R-own') }
        .to change { user.reload.counters['reactions'].to_i }.by(1)
    end
  end

  describe 'taggable' do
    it_behaves_like 'taggable_element_before_and_after_create'
    it_behaves_like 'taggable_element_before_and_after_collection_update'
  end

  describe 'reaction_type' do
    it 'defaults to standard when blank' do
      reaction = build(:reaction, reaction_type: nil, creator: build(:user))

      reaction.validate

      expect(reaction.reaction_type).to eq('standard')
    end

    it 'persists standard as the default reaction type' do
      reaction = create(:reaction)

      expect(reaction.reload.reaction_type).to eq('standard')
      expect(reaction).to be_standard
    end

    it 'supports interaction reactions' do
      reaction = create(:reaction, reaction_type: 'interaction')

      expect(reaction).to be_interaction
      expect(reaction).not_to be_standard
    end
  end

  describe 'legacy concentration compatibility' do
    it 'derives the legacy reader and stored flag from concentration_mode' do
      reaction = build(:reaction, concentration_mode: 'reaction_volume')

      reaction.validate

      expect(reaction.use_reaction_volume).to be(true)
      expect(reaction[:use_reaction_volume]).to be(true)
    end

    it 'keeps concentration_mode authoritative over a stale stored flag' do
      reaction = build(:reaction, concentration_mode: 'combined')
      reaction[:use_reaction_volume] = true

      reaction.validate

      expect(reaction.use_reaction_volume).to be(false)
      expect(reaction[:use_reaction_volume]).to be(false)
    end
  end

  describe '#auto_format_temperature!' do
    {
      'a temperature without data' => { 'userText' => '25', 'valueUnit' => '°C' },
      'a data point with a numeric value' => { 'userText' => '', 'data' => [{ 'time' => '00:10:00', 'value' => 25 }] },
      'a data point without value' => { 'userText' => '', 'data' => [{ 'time' => '00:10:00', 'value' => nil }] },
      'a null temperature' => nil,
    }.each do |description, temperature|
      it "saves a reaction with #{description}" do
        reaction = create(:reaction)
        reaction.temperature = temperature

        expect { reaction.save! }.not_to raise_error
      end
    end

    it 'keeps the digits of a numeric data point' do
      reaction = create(:reaction)
      reaction.update!(temperature: { 'data' => [{ 'time' => '00:10:00', 'value' => 25 }] })

      expect(reaction.reload.temperature['data'].first['value']).to eq('25')
    end
  end

  describe '#temperature_display_with_unit' do
    test_cases = [
      {
        description: 'numeric user text',
        temperature: { 'userText' => '25.5678', 'data' => [], 'valueUnit' => '°C' },
        expected: '25.5678 °C',
      },
      {
        description: 'a numeric range containing a negative value',
        temperature: { 'userText' => '-10 ~ 5', 'data' => [], 'valueUnit' => '°C' },
        expected: '-10 ~ 5 °C',
      },
      {
        description: 'a range with an unspaced hyphen',
        temperature: { 'userText' => '20-25', 'data' => [], 'valueUnit' => '°C' },
        expected: '20-25 °C',
      },
      {
        description: 'a range with an unspaced tilde',
        temperature: { 'userText' => '21~25', 'data' => [], 'valueUnit' => '°C' },
        expected: '21~25 °C',
      },
      {
        description: 'a range with an en dash',
        temperature: { 'userText' => '21 – 25', 'data' => [], 'valueUnit' => '°C' },
        expected: '21 – 25 °C',
      },
      {
        description: 'a range using to',
        temperature: { 'userText' => '-78 to 25', 'data' => [], 'valueUnit' => '°C' },
        expected: '-78 to 25 °C',
      },
      {
        description: 'a numeric value with a decimal comma',
        temperature: { 'userText' => '25,5', 'data' => [], 'valueUnit' => '°C' },
        expected: '25,5 °C',
      },
      {
        description: 'a single generated data point',
        temperature: { 'userText' => '', 'data' => [{ 'value' => 25 }], 'valueUnit' => '°C' },
        expected: '25 °C',
      },
      {
        description: 'a generated data range',
        temperature: {
          'userText' => '',
          'data' => [{ 'value' => '21' }, { 'value' => '5' }],
          'valueUnit' => '°C',
        },
        expected: '5 ~ 21 °C',
      },
      {
        description: 'free text',
        temperature: { 'userText' => 'reflux', 'data' => [], 'valueUnit' => '°C' },
        expected: 'reflux',
      },
      {
        description: 'an empty temperature',
        temperature: { 'userText' => '', 'data' => [], 'valueUnit' => '°C' },
        expected: '',
      },
      {
        description: 'a nil temperature',
        temperature: nil,
        expected: '',
      },
    ]

    test_cases.each do |test_case|
      it "formats #{test_case[:description]}" do
        reaction = described_class.new(temperature: test_case[:temperature])

        expect(reaction.temperature_display_with_unit).to eq(test_case[:expected])
      end
    end
  end

  describe '#variations' do
    let(:reaction) { create(:reaction) }

    it 'returns an empty array when the variations column is nil' do
      reaction.update_columns(variations: nil) # rubocop:disable Rails/SkipsModelValidations

      expect(reaction.reload.variations).to eq([])
    end

    it 'returns the variations in id order, whatever order the jsonb keys come back in' do
      variations = { 'c' => { 'id' => 1 }, 'a' => { 'id' => 2 }, 'b' => { 'id' => 3 } }
      reaction.update_columns(variations: variations) # rubocop:disable Rails/SkipsModelValidations
      reaction.reload

      expect(reaction[:variations].values.pluck('id')).to eq([2, 3, 1])
      expect(reaction.variations.pluck('id')).to eq([1, 2, 3])
    end

    {
      'a string' => ['str', []],
      'a number' => [1, []],
      'a list with a null row' => [[nil, { 'id' => 1 }], [{ 'id' => 1 }]],
      'a hash with a null row' => [{ 'a' => nil, 'b' => { 'id' => 1 } }, [{ 'id' => 1 }]],
    }.each do |description, (stored, expected)|
      it "returns only the rows that are objects when the column holds #{description}" do
        reaction.update_columns(variations: stored) # rubocop:disable Rails/SkipsModelValidations

        expect(reaction.reload.variations).to eq(expected)
      end
    end
  end

  describe '#assign_attachment_to_variation' do
    let(:reaction) { create(:reaction) }

    context 'when the variations column is nil' do
      before { reaction.update_columns(variations: nil) } # rubocop:disable Rails/SkipsModelValidations

      it 'does not raise' do
        expect { reaction.assign_attachment_to_variation('1', 123) }.not_to raise_error
      end
    end

    context 'when the variation id matches an existing variation' do
      before do
        reaction.update!(
          variations: {
            'uuid-1' => { 'id' => '1', 'metadata' => { 'analyses' => [], 'notes' => '' } },
          },
        )
      end

      it 'adds the analysis id to that variation only once' do
        reaction.assign_attachment_to_variation('1', 42)
        reaction.assign_attachment_to_variation('1', 42)

        variation = reaction.reload.variations.find { |v| v['id'] == '1' }
        expect(variation['metadata']['analyses']).to eq([42])
      end
    end
  end

  describe '#update_svg_file!' do
    let(:composer_instance) do
      instance_double(SVG::ReactionComposer, compose_reaction_svg_and_save: 'composed.svg')
    end
    let(:product) { create(:sample) }

    before do
      allow(SVG::ReactionComposer).to receive(:new).and_return(composer_instance)
      allow(SVG::ProductsComposer).to receive(:new).and_return(composer_instance)
    end

    context 'when reaction_type is standard' do
      let(:reaction) do
        create(:reaction, reaction_type: 'standard', products: [product], reaction_svg_file: nil)
      end

      it 'composes the scheme with SVG::ReactionComposer and shows yields' do
        reaction

        expect(SVG::ProductsComposer).not_to have_received(:new)
        expect(SVG::ReactionComposer).to have_received(:new).with(
          hash_including(:starting_materials, :reactants, :products),
          hash_including(show_yield: true),
        )
      end
    end

    context 'when reaction_type is interaction' do
      let(:reaction) do
        create(:reaction, reaction_type: 'interaction', products: [product], reaction_svg_file: nil)
      end

      it 'composes the scheme with SVG::ProductsComposer and hides yields' do
        reaction

        expect(SVG::ReactionComposer).not_to have_received(:new)
        expect(SVG::ProductsComposer).to have_received(:new).with(
          hash_including(:starting_materials, :reactants, :products),
          hash_including(show_yield: false),
        )
      end
    end
  end

  describe 'replaced scheme image files' do
    let(:images_dir) { Rails.public_path.join('images', 'reactions') }
    let(:tag) { SecureRandom.hex(6) }
    let(:old_name) { "scheme-old-#{tag}.svg" }
    let(:new_name) { "scheme-new-#{tag}.svg" }
    let(:middle_name) { "scheme-middle-#{tag}.svg" }
    let(:composed) { { name: old_name } }
    let(:composer) { instance_double(SVG::ReactionComposer) }
    let!(:reaction) { create(:reaction) }

    def scheme_file(name)
      images_dir.join(name)
    end

    before do
      FileUtils.mkdir_p(images_dir)
      allow(SVG::ReactionComposer).to receive(:new).and_return(composer)
      allow(composer).to receive(:compose_reaction_svg_and_save) do
        scheme_file(composed[:name]).write('<svg></svg>')
        composed[:name]
      end
      reaction.update!(name: 'first save')
      composed[:name] = new_name
    end

    after do
      [old_name, new_name, middle_name].each { |name| FileUtils.rm_f(scheme_file(name)) }
    end

    it 'marks that the previous file is deleted after the commit' do
      expect(described_class::SCHEME_FILE_AFTER_COMMIT).to be(true)
    end

    it 'deletes the previous file once the save committed' do
      reaction.update!(name: 'second save')

      expect(scheme_file(old_name)).not_to exist
      expect(scheme_file(new_name)).to exist
      expect(reaction.reload.reaction_svg_file).to eq(new_name)
    end

    it 'deletes the previous file when the scheme is stored without a save' do
      reaction.update_svg_file!
      reaction.update_columns(reaction_svg_file: new_name) # rubocop:disable Rails/SkipsModelValidations
      reaction.delete_replaced_svg_files

      expect(scheme_file(old_name)).not_to exist
      expect(scheme_file(new_name)).to exist
    end

    it 'keeps the previous file while the save is still inside an open transaction' do
      described_class.transaction do
        reaction.update!(name: 'second save')

        expect(scheme_file(old_name)).to exist
      end
    end

    it 'keeps the previous file and removes the new one when the save is rolled back' do
      described_class.transaction do
        reaction.update!(name: 'second save')
        raise ActiveRecord::Rollback
      end

      expect(scheme_file(old_name)).to exist
      expect(scheme_file(new_name)).not_to exist
      expect(reaction.reload.reaction_svg_file).to eq(old_name)
    end

    it 'removes the new file of a first save that is rolled back' do
      composed[:name] = middle_name
      described_class.transaction do
        create(:reaction)
        raise ActiveRecord::Rollback
      end

      expect(scheme_file(middle_name)).not_to exist
    end

    it 'keeps the previous file when another reaction still names it' do
      other = create(:reaction)
      other.update_column(:reaction_svg_file, old_name) # rubocop:disable Rails/SkipsModelValidations

      reaction.update!(name: 'second save')

      expect(scheme_file(old_name)).to exist
    end

    it 'keeps the new file when another reaction names it and the save is rolled back' do
      other = create(:reaction)
      other.update_column(:reaction_svg_file, new_name) # rubocop:disable Rails/SkipsModelValidations
      scheme_file(new_name).write('<svg></svg>')

      described_class.transaction do
        reaction.update!(name: 'second save')
        raise ActiveRecord::Rollback
      end

      expect(scheme_file(new_name)).to exist
    end

    it 'deletes every replaced file when one transaction saves the scheme twice' do
      described_class.transaction do
        reaction.update!(name: 'second save')
        composed[:name] = middle_name
        reaction.update!(name: 'third save')
      end

      expect(scheme_file(old_name)).not_to exist
      expect(scheme_file(new_name)).not_to exist
      expect(scheme_file(middle_name)).to exist
    end
  end

  describe 'deletion' do
    let(:collection) { create(:collection) }
    let(:literature) { create(:literature, reaction: reaction) }
    let(:s1) { create(:sample) }
    let(:s2) { create(:sample) }
    let(:s3) { create(:sample) }
    let(:s4) { create(:sample) }
    let(:reaction) do
      create(
        :reaction, starting_materials: [s1], solvents: [s2],
                   reactants: [s3], products: [s4],
                   collections: [collection]
      )
    end

    before { reaction.destroy }

    it 'destroys associations properly' do
      expect(reaction.collections_reactions).to eq []
      expect(
        reaction.collections.with_deleted.pluck(:deleted_at, :id)
      ).to eq([[nil, collection.id]])
      expect(
        [
          reaction.reactions_reactant_samples,
          reaction.reactions_product_samples,
          reaction.reactions_starting_material_samples,
          reaction.reactions_solvent_samples
        ].flatten.compact
      ).to eq []
      expect(Literature.count).to eq 0
    end

    it 'only soft deletes reaction and associated samples' do
      expect(reaction.deleted_at).not_to be_nil
      expect(
        [
          reaction.reactions_starting_material_samples
                  .only_deleted.pluck(:sample_id),
          reaction.reactions_solvent_samples.only_deleted.pluck(:sample_id),
          reaction.reactions_reactant_samples.only_deleted.pluck(:sample_id),
          reaction.reactions_product_samples.only_deleted.pluck(:sample_id)
        ].flatten
      ).to eq [s1.id, s2.id, s3.id, s4.id]
    end
  end

  describe 'include ReactionRinchi' do
    it_behaves_like 'Esterification'
    # it_behaves_like '1_reactant_-_no_structure'
    it_behaves_like 'Inverted_stereochemistry'
  end

  describe 'create private note' do
    let(:reaction) { create(:reaction) }
    let(:note_1) do
      create(:private_note, content: 'Note 1', noteable_id: reaction.id, noteable_type: 'Reaction')
    end

    before do
      reaction.update(private_notes: [note_1])
    end

    it 'is possible to create a valid private note' do
      expect(reaction.private_notes).not_to be_nil
    end

    context 'is content valid' do
      let(:n) { reaction.private_notes[0] }
      it 'is content valid' do
        expect(n.content).to eq note_1.content
      end
    end
  end
  describe 'create private note' do
    let(:reaction) { create(:reaction) }

    let(:note_1) { create(:private_note, content: 'Note 1', noteable_id: reaction.id, noteable_type: 'Reaction') }

    before do
      reaction.update(private_notes: [note_1])
    end

    it 'is possible to create a valid private note' do
      expect(reaction.private_notes).not_to be_nil
    end

    context 'is content valid' do
      let(:n) { reaction.private_notes[0] }
      it 'is content valid' do
        expect(n.content).to eq note_1.content
      end
    end

  end
end
