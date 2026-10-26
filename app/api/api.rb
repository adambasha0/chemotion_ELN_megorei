# frozen_string_literal: true

# module API
require 'grape-entity'
require 'grape-swagger'

# rubocop:disable Metrics/ClassLength -- one `mount` per API resource; length tracks resource
# count, not complexity.
class API < Grape::API
  include LogidzeModule

  format :json
  prefix :api
  version 'v1'

  # TODO: needs to be tested,
  # source: http://funonrails.com/2014/03/api-authentication-using-devise-token/
  helpers do # rubocop:disable Metrics/BlockLength
    def present(*args)
      options = args.many? ? args.extract_options! : {}

      options[:current_user] = current_user

      super(*args, options)
    end

    def current_user
      @current_user ||= detect_current_user
    end

    def detect_current_user
      detect_current_user_from_session || detect_current_user_from_api_token || detect_current_user_from_oauth_token ||
        detect_current_user_from_jwt
    end

    def detect_current_user_from_session
      ::WardenAuthentication.new(env).current_user
    end

    def detect_current_user_from_jwt
      decoded_token = JsonWebToken.decode(current_token)
      user_id = decoded_token[:user_id]

      User.find(user_id)
    rescue StandardError
      nil
    end

    def detect_current_user_from_api_token
      return nil unless current_token&.start_with?('chemtoken_')

      @current_api_token = ApiToken.authenticate(current_token)
      @current_api_token&.user
    rescue StandardError
      nil
    end

    # An OAuth access token is audience-bound to the MCP endpoint and acts as its grant's agent ApiToken.
    def detect_current_user_from_oauth_token
      return nil unless OauthToken.access_token?(current_token) && mcp_request?

      @current_api_token = OauthToken.authenticate_access(current_token, resource: Oauth::Metadata.resource_url)
      @current_api_token&.user
    end

    def mcp_request?
      request.path.match?(%r{\A/api/v1/mcp(?:\.json)?/?\z})
    end

    # The ApiToken this request authenticated with; nil for session and JWT requests.
    def current_api_token
      current_user && @current_api_token
    end

    # Agent tokens (ApiToken#agent_token?) are accepted on the MCP endpoint only.
    def agent_token_outside_mcp?
      return false unless current_token&.start_with?('chemtoken_')
      return false if mcp_request?

      current_api_token&.agent_token? || false
    end

    def current_token
      request.headers['Authorization'].split.last if token_in_header?
    end

    def token_in_header?
      request.headers['Authorization'].present?
    end

    def user_ids
      @user_ids ||= current_user ? (current_user.group_ids + [current_user.id]) : [0]
    end

    # On the MCP endpoint the 401 points OAuth clients to the protected resource metadata (RFC 9728).
    def authenticate!
      return if current_user

      challenge = Oauth::Metadata.challenge(invalid_token: token_in_header?) if mcp_request?
      error!('401 Unauthorized', 401, challenge ? { 'WWW-Authenticate' => challenge } : nil)
    end

    def public_request?
      request.path.start_with?(
        '/api/v1/authentication/',
        '/api/v1/public/',
        '/api/v1/ketcher/layout',
        '/api/v1/gate/receiving',
        '/api/v1/gate/ping',
      )
    end

    def cache_key(search_method, arg, molfile, collection_id, molecule_sort, opt) # rubocop:disable Metrics/ParameterLists
      molecule_sort = molecule_sort == 1
      inchikey = Chemotion::OpenBabelService.inchikey_from_molfile molfile

      [
        latest_updated,
        search_method,
        arg,
        inchikey,
        collection_id,
        molecule_sort,
        opt,
      ]
    end

    def to_snake_case_key(key)
      key.to_s.underscore.to_sym
    end

    def to_rails_snake_case(val)
      case val
      when Array
        val.map { |v| to_rails_snake_case(v) }
      when Hash
        Hash[val.map { |k, v| [to_snake_case_key(k), to_rails_snake_case(v)] }] # rubocop:disable Style/HashConversion
      else
        val
      end
    end

    def to_camelcase_key(key)
      key.to_s.camelcase(:lower).to_sym
    end

    def to_json_camel_case(val)
      case val
      when Array
        val.map { |v| to_json_camel_case(v) }
      when Hash
        Hash[val.map { |k, v| [to_camelcase_key(k), to_json_camel_case(v)] }] # rubocop:disable Style/HashConversion
      else
        val
      end
    end
  end

  before do
    authenticate! unless public_request?
    error!('403 Forbidden: AI agent tokens are only accepted on /api/v1/mcp', 403) if agent_token_outside_mcp?
  end

  # desc: whitelisted tables and columns for advanced_search
  WL_TABLES = {
    'samples' => %w[
      name short_label external_label xref content is_top_secret decoupled
      stereo boiling_point melting_point density molarity_value target_amount_value
      description location purity solvent inventory_sample sum_formula molecular_mass
      dry_solvent
    ],
    'reactions' => %w[
      name short_label status conditions rxno content temperature duration
      role reaction_type purification tlc_solvents tlc_description rf_value dangerous_products
      plain_text_description plain_text_observation
    ],
    'wellplates' => %w[name short_label readout_titles content plain_text_description],
    'screens' => %w[name collaborator requirements conditions result content plain_text_description],
    'research_plans' => %w[name body content],
    'elements' => %w[name short_label],
    'sequence_based_macromolecule_samples' => %w[
      name function_or_application obtained_by supplier concentration_value molarity_value activity_per_volume_value
      activity_per_mass_value formulation purity purity_detection purification_method organism taxon_id strain tissue
    ],
  }.freeze

  TARGET = Rails.env.production? ? 'https://www.chemotion-repository.net/' : 'http://localhost:3000/'

  # TODO: unify ELEMENTS and ELEMENT_CLASS. ELEMENTS is only used to iterate over ELEMENT_CLASS, which can be simply
  #       replaced by ELEMENT_CLASS.keys if required
  ELEMENTS = %w[
    research_plan screen wellplate reaction sample cell_line device_description
    sequence_based_macromolecule_sample vessel
  ].freeze

  ELEMENT_CLASS = {
    'research_plan' => ResearchPlan,
    'screen' => Screen,
    'wellplate' => Wellplate,
    'reaction' => Reaction,
    'sample' => Sample,
    'cell_line' => CelllineSample,
    'device_description' => DeviceDescription,
    'vessel' => Vessel,
    'sequence_based_macromolecule_sample' => SequenceBasedMacromoleculeSample,
  }.freeze

  mount Chemotion::LiteratureAPI
  mount Chemotion::CasLookupAPI
  mount Chemotion::ContainerAPI
  mount Chemotion::MoleculeAPI
  mount Chemotion::CollectionAPI
  mount Chemotion::SampleAPI
  mount Chemotion::ReactionAPI
  mount Chemotion::WellplateAPI
  mount Chemotion::ResearchPlanAPI
  mount Chemotion::ResearchPlanMetadataAPI
  mount Chemotion::ScreenAPI
  mount Chemotion::UserAPI
  mount Chemotion::GroupAPI
  mount Chemotion::UserLabelAPI
  mount Chemotion::ReactionSvgAPI
  mount Chemotion::PermissionAPI
  mount Chemotion::SuggestionAPI
  mount Chemotion::SearchAPI
  mount Chemotion::ReportAPI
  mount Chemotion::AttachmentAPI
  mount Chemotion::PublicAPI
  mount Chemotion::ProfileAPI
  mount Chemotion::CodeLogAPI
  mount Chemotion::InboxAPI
  mount Chemotion::GateAPI
  mount Chemotion::ElementAPI
  mount Chemotion::ExplorerAPI
  mount Chemotion::ChemSpectraAPI
  mount Chemotion::InstrumentAPI
  mount Chemotion::MessageAPI
  mount Chemotion::AdminAPI
  mount Chemotion::AdminUserAPI
  mount Chemotion::AdminInfoSupportAPI
  mount Chemotion::EditorAPI
  mount Chemotion::UiAPI
  mount Chemotion::OlsTermsAPI
  mount Chemotion::PredictionAPI
  mount Chemotion::ComputeTaskAPI
  mount Chemotion::TextTemplateAPI
  mount Chemotion::ReportTemplateAPI
  mount Chemotion::PrivateNoteAPI
  mount Chemotion::NmrdbAPI
  mount Chemotion::MeasurementsAPI
  mount Chemotion::AttachableAPI
  mount Chemotion::SampleTaskAPI
  mount Chemotion::ThirdPartyAppAPI
  mount Chemotion::CalendarEntryAPI
  mount Chemotion::CommentAPI
  mount Chemotion::CellLineAPI
  # Must precede Labimotion::LabimotionAPI: it overrides three converter routes
  # the gem cannot serve, and Grape cascades the rest through to the gem.
  mount Chemotion::ConverterAPI
  mount Labimotion::LabimotionAPI
  mount Chemotion::InventoryAPI
  mount Chemotion::AffiliationAPI
  mount Chemotion::AdminDeviceAPI
  mount Chemotion::AdminDeviceMetadataAPI
  mount Chemotion::ChemicalAPI
  mount Chemotion::DeviceDescriptionAPI
  mount Chemotion::VersionAPI
  mount Chemotion::ComponentAPI
  mount Chemotion::VesselAPI
  mount Chemotion::SequenceBasedMacromoleculeAPI
  mount Chemotion::SequenceBasedMacromoleculeSampleAPI
  mount Chemotion::CollectionShareAPI
  mount Chemotion::CollectionElementsAPI
  mount Chemotion::AuthenticationAPI
  mount Chemotion::McpAPI
  mount Chemotion::AgentActionExportAPI
  mount Chemotion::AgentActionAPI

  if Rails.env.development?
    add_swagger_documentation(info: {
                                title: 'Chemotion ELN',
                                version: '1.0',
                              })
  end
end
# rubocop:enable Metrics/ClassLength
