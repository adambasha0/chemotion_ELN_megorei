# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/analysis_fixtures'

RSpec.describe Mcp::Tools::Analysis::CheckEntries do
  include_context 'with mcp analysis fixtures'

  let(:chalcone) do
    sample_for('O=C(/C=C/c1ccccc1)c1ccccc1', name: 'chalcone', real_amount_value: 1.5, real_amount_unit: 'g')
  end
  let(:aldehyde) { sample_for('O=Cc1ccccc1', name: 'benzaldehyde', target_amount_value: 0.5) }
  let(:description) { { 'ops' => [{ 'insert' => "Stirred overnight\n" }] } }
  let!(:reaction) do
    reaction_with(name: 'Aldol', status: 'Successful', description: description,
                  materials: { starting_material: [[aldehyde, 1.0]], product: [[chalcone, 0.7]] })
  end

  def check(arguments = {}, as: server)
    tool_data('check_entries', arguments, as: as)
  end

  def messages(check_name, arguments = {})
    check(arguments.merge('checks' => [check_name]))[:findings].pluck(:message)
  end

  def kind_of_analysis(sample, kind, status = 'Confirmed')
    sample.container.analyses.first.update!(
      extended_metadata: { 'kind' => kind, 'status' => status, 'content' => '' },
    )
  end

  it 'reports nothing for a complete reaction' do
    data = check('element_types' => ['reaction'])

    expect(data).to include(findings: [], findings_total: 0)
    expect(data[:counts].values.uniq).to eq [0]
  end

  describe 'yield_missing' do
    it 'flags a done product without yield or isolated amount' do
      reaction.reactions_product_samples.first.update!(equivalent: nil)

      expect(messages('yield_missing')).to eq ["product #{chalcone.short_label} has no yield"]
    end

    it 'flags a yield without an isolated amount' do
      chalcone.update_column(:real_amount_value, nil) # rubocop:disable Rails/SkipsModelValidations

      expect(messages('yield_missing')).to eq ["product #{chalcone.short_label} has no isolated amount"]
    end

    it 'ignores reactions that are not done' do
      chalcone.update!(real_amount_value: nil)
      reaction.update!(status: 'Running')

      expect(messages('yield_missing')).to be_empty
    end

    it 'does not flag decoupled products' do
      chalcone.update!(real_amount_value: nil, decoupled: true)

      expect(messages('yield_missing')).to be_empty
    end
  end

  it 'flags a yield above 100 %' do
    reaction.reactions_product_samples.first.update!(equivalent: 1.25)

    expect(messages('yield_over_100')).to eq ["product #{chalcone.short_label} has a yield of 125.0 %"]
  end

  describe 'product_not_characterised' do
    it 'flags a product without analysis' do
      chalcone.container.analyses.each(&:destroy)

      expect(messages('product_not_characterised')).to eq ["product #{chalcone.short_label} has no analysis"]
    end

    it 'flags a product whose analyses are neither NMR nor mass spectrometry' do
      kind_of_analysis(chalcone, 'CHMO:0000497 | infrared absorption spectroscopy (IR)')

      expect(messages('product_not_characterised'))
        .to eq ["product #{chalcone.short_label} has no NMR or mass spectrometry analysis"]
    end

    it 'accepts mass spectrometry' do
      kind_of_analysis(chalcone, 'CHMO:0000470 | mass spectrometry (MS)')

      expect(messages('product_not_characterised')).to be_empty
    end
  end

  it 'reports unconfirmed analyses of done reactions as info' do
    kind_of_analysis(chalcone, 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)', 'Unconfirmed')

    data = check('checks' => ['analysis_unconfirmed'])

    expect(data[:findings]).to contain_exactly(
      include(severity: 'info', message: "product #{chalcone.short_label} has 1 unconfirmed analysis(es)"),
    )
  end

  describe 'stale_reaction' do
    it 'flags Running after 14 days and Planned after 60 by default' do
      running = backdate(reaction_with(status: 'Running'), created: 20.days.ago)
      planned = backdate(reaction_with(status: 'Planned'), created: 30.days.ago)

      expect(check('checks' => ['stale_reaction'])[:findings].pluck(:id)).to eq [running.id]
      expect(planned).to be_persisted
    end

    it 'takes the thresholds as input' do
      planned = backdate(reaction_with(status: 'Planned'), created: 30.days.ago)

      data = check('checks' => ['stale_reaction'], 'stale_planned_days' => 20)

      expect(data[:findings])
        .to contain_exactly(include(id: planned.id, message: 'Planned and not updated for 30 days'))
    end
  end

  it 'flags starting materials without amount' do
    aldehyde.update!(target_amount_value: 0)

    expect(messages('amount_missing')).to eq ["starting material #{aldehyde.short_label} has no amount"]
  end

  describe 'equivalents_odd' do
    it 'flags equivalents of 0 or above 50' do
      reaction.reactions_starting_material_samples.first.update!(equivalent: 60)
      create(:reactions_reactant_sample, reaction: reaction, sample: sample_for('CC(=O)C'), equivalent: 0)

      expect(messages('equivalents_odd')).to contain_exactly(include('60.0 equivalents'), include('0.0 equivalents'))
    end

    it 'flags a reaction without reference material' do
      reaction.reactions_starting_material_samples.first.update!(reference: false)

      expect(messages('equivalents_odd')).to eq ['no reference material is set']
    end
  end

  it 'flags a done reaction without description and observation as info' do
    reaction.update!(description: { 'ops' => [{ 'insert' => "\n" }] }, observation: {})

    expect(check('checks' => ['description_empty'])[:findings])
      .to contain_exactly(include(severity: 'info', message: 'description and observation are empty'))
  end

  describe 'structure_missing' do
    it 'flags samples without structure but not decoupled ones' do
      dummy = Molecule.find_or_create_dummy
      bare = create(:sample, creator: user, collections: [own_collection], molecule: dummy)
      create(:sample, creator: user, collections: [own_collection], molecule: dummy, decoupled: true,
                      sum_formula: 'C2H6')

      expect(check('checks' => ['structure_missing'])[:findings].pluck(:id)).to eq [bare.id]
    end
  end

  describe 'findings' do
    before { reaction.update!(description: { 'ops' => [{ 'insert' => "\n" }] }, observation: {}) }

    it 'carry the element, owner and link, warnings before info' do
      chalcone.update!(real_amount_value: nil)

      findings = check('element_types' => ['reaction'])[:findings]

      expect(findings.pluck(:severity)).to eq %w[warning info]
      expect(findings.first).to include(
        check: 'yield_missing', element_type: 'reaction', id: reaction.id, short_label: reaction.short_label,
        name: 'Aldol', owner: user.name, url: include("/reaction/#{reaction.id}")
      )
    end

    it 'counts findings per check' do
      expect(check('checks' => %w[description_empty yield_missing])[:counts])
        .to eq(description_empty: 1, yield_missing: 0)
    end
  end

  describe 'scope' do
    let!(:foreign) do
      reaction_with(collection: foreign_collection, creator: other_user, status: 'Running',
                    materials: { starting_material: [[aldehyde, 1.0]] }).tap { |r| backdate(r, created: 30.days.ago) }
    end

    it 'checks only readable collections' do
      expect(check('checks' => ['stale_reaction'])[:findings]).to be_empty
    end

    it 'includes shared collections at full detail and names the owner' do
      share(foreign_collection)

      expect(check('checks' => ['stale_reaction'])[:findings])
        .to contain_exactly(include(id: foreign.id, owner: other_user.name))
    end

    it 'lists reactions shared with restricted sample detail instead of checking them' do
      share(foreign_collection, sample: 0)

      data = check('checks' => ['stale_reaction'])

      expect(data[:findings]).to be_empty
      expect(data[:skipped_reactions]).to eq [{ id: foreign.id, short_label: foreign.short_label }]
    end

    it 'limits to one collection and refuses an unreadable one' do
      expect(tool_error('check_entries', 'collection_id' => foreign_collection.id)).to include('not readable')
      expect(check('collection_id' => own_collection.id)).to include(collection_id: own_collection.id)
    end

    it 'respects the collections of a restricted agent token' do
      share(foreign_collection)
      allow(Mcp::Permissions).to receive(:for_token).and_return(restricted_to(own_collection.id))
      as = Mcp::Server.new(user: user)

      expect(check({ 'checks' => ['stale_reaction'] }, as: as)[:findings]).to be_empty
    end
  end

  describe 'since and limit' do
    let!(:old) { backdate(reaction_with(status: 'Running'), created: 40.days.ago) }

    it 'filters by updated_at' do
      expect(check('checks' => ['stale_reaction'], 'since' => 30.days.ago.to_date.iso8601)[:findings]).to be_empty
      expect(check('checks' => ['stale_reaction'], 'since' => 50.days.ago.to_date.iso8601)[:findings].pluck(:id))
        .to eq [old.id]
    end

    it 'scans the most recently updated elements up to limit and says so' do
      data = check('checks' => ['stale_reaction'], 'limit' => 1)

      expect(data).to include(scanned: { reaction: 1 }, truncated: { reaction: 2 })
      expect(data[:findings]).to be_empty
    end

    it 'rejects a bad limit, check or date' do
      expect(tool_error('check_entries', 'limit' => 5000)).to include('limit must be')
      expect(tool_error('check_entries', 'checks' => ['nope'])).to include('Unknown checks')
      expect(tool_error('check_entries', 'since' => 'soon')).to include('ISO 8601')
    end
  end

  it 'writes nothing' do
    tool = described_class.new(user: user)
    tool.call({})

    expect(tool.changes).to be_empty
    expect(described_class.annotations[:readOnlyHint]).to be true
  end
end
