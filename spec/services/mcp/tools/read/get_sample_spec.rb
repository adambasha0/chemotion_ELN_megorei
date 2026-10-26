# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetSample do
  include_context 'with mcp read tools'

  let(:molecule) { create(:molecule, sum_formular: 'C9H8O4', iupac_name: 'acetylsalicylic acid') }
  let(:sample) do
    create(:sample, name: 'Aspirin batch', creator: user, collections: [own_collection], molecule: molecule,
                    xref: { 'cas' => '50-78-2' }, description: 'White powder', purity: 0.98)
  end

  def get(id = sample.id, **options)
    tool_data('get_sample', { 'id' => id }, **options)
  end

  it 'returns the sample with molecule, CAS and the collections it is in' do
    expect(get).to include(
      id: sample.id, short_label: sample.short_label, name: 'Aspirin batch', cas: '50-78-2',
      description: 'White powder', purity: 0.98, created_at: sample.created_at.iso8601,
      molecule: include(sum_formula: 'C9H8O4', iupac_name: 'acetylsalicylic acid'),
      collections: [include(id: own_collection.id, label: 'Own project')]
    )
  end

  it 'lists the reactions the sample belongs to with its role' do
    reaction = create(:reaction, name: 'Esterification', creator: user, collections: [own_collection])
    create(:reactions_product_sample, reaction: reaction, sample: sample)

    expect(get[:reactions]).to eq [{ id: reaction.id, short_label: reaction.short_label,
                                     name: 'Esterification', role: 'product' }]
  end

  it 'omits reactions the user cannot read' do
    foreign_reaction = create(:reaction, creator: other_user, collections: [foreign_collection])
    create(:reactions_product_sample, reaction: foreign_reaction, sample: sample)

    expect(get).not_to have_key(:reactions)
  end

  it 'only names collections the user can access' do
    foreign_collection.samples << sample

    expect(get[:collections].pluck(:id)).to eq [own_collection.id]
  end

  it 'names only the collections a restricted agent token allows' do
    second = create(:collection, user: user, label: 'Second project')
    second.samples << sample
    tool = described_class.new(user: user, permissions: restricted_to(second.id))

    expect(tool.call('id' => sample.id)[:collections].pluck(:label)).to eq ['Second project']
  end

  describe 'permissions' do
    let(:foreign_sample) { create(:sample, creator: other_user, collections: [foreign_collection]) }

    it 'refuses a sample of another user' do
      expect(tool_error('get_sample', 'id' => foreign_sample.id)).to include('not found or not readable')
    end

    it 'answers an unknown id exactly like an unreadable one' do
      unknown = Sample.maximum(:id).to_i + 1

      expect(tool_error('get_sample', 'id' => unknown)).to eq "Sample #{unknown} not found or not readable"
      expect(tool_error('get_sample', 'id' => foreign_sample.id))
        .to eq "Sample #{foreign_sample.id} not found or not readable"
    end

    it 'returns a sample shared at full detail' do
      share(foreign_collection)

      expect(get(foreign_sample.id)).to include(id: foreign_sample.id)
    end

    it 'refuses a sample shared with a restricted detail level' do
      share(foreign_collection, sample: 5)

      expect(tool_error('get_sample', 'id' => foreign_sample.id)).to include('restricted detail level (5 of 10)')
    end

    it 'refuses a sample outside the collections a restricted agent token allows' do
      other = create(:collection, user: user)
      tool = described_class.new(user: user, permissions: restricted_to(other.id))

      expect { tool.call('id' => sample.id) }.to raise_error(Mcp::ToolError, /not found or not readable/)
    end
  end

  it 'requires an integer id' do
    expect(tool_error('get_sample', 'id' => 'abc')).to include('id must be an integer')
    expect(tool_error('get_sample')).to include('Missing required argument: id')
  end
end
