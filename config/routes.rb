# rubocop:disable Metrics/BlockLength, Layout/LineLength, Style/FrozenStringLiteralComment
#
Rails.application.routes.draw do
  # MCP file transfer by signed URL, ahead of the Grape mount; plain Rack so file bodies skip parameter parsing.
  match '/api/v1/mcp/uploads/:token', via: %i[put post], constraints: { token: /[A-Za-z0-9_-]+/ },
                                      to: ->(env) { Mcp::Tools::Files::UploadEndpoint.call(env) }
  get '/api/v1/mcp/files/:token', constraints: { token: /[A-Za-z0-9_-]+/ },
                                  to: ->(env) { Mcp::Tools::Files::DownloadEndpoint.call(env) }

  post '/graphql', to: 'graphql#execute' unless Rails.env.production?
  post '/csp-violation-report', to: 'csp_reports#create'

  if ENV['DEVISE_DISABLED_SIGN_UP'].presence == 'true'
    devise_for :users, controllers: { registrations: 'users/registrations', omniauth_callbacks: 'users/omniauth', sessions: 'users/sessions' }, skip: [:registrations]
    as :user do
      get 'sign_in' => 'devise/sessions#new'
      get 'users/sign_up' => 'devise/sessions#new', as: 'new_user_registration'
      get 'users/edit' => 'devise/registrations#edit', as: 'edit_user_registration'
      get 'users/confirmation/new' => 'devise/sessions#new', as: 'new_confirmation'
      put 'users' => 'devise/registrations#update', :as => 'user_registration'
    end
  else
    devise_for :users, controllers: { registrations: 'users/registrations', omniauth_callbacks: 'users/omniauth', sessions: 'users/sessions' }
  end

  authenticated :user, ->(u) { u.type == 'Admin' } do
    root to: 'pages#admin', as: :admin_root
    get 'admin', to: 'pages#admin'
    get 'mydb/*any', to: 'pages#admin'
    get 'mydb', to: 'pages#admin'
  end

  authenticated :user, ->(u) { u.type == 'Group' } do
    root to: 'pages#cnc', as: :group_root
    get 'group', to: 'pages#cnc'
    get 'mydb/*any', to: 'pages#cnc'
    get 'mydb', to: 'pages#cnc'
  end

  authenticated :user do
    root to: redirect('mydb'), as: :authenticated_root
  end

  authenticate :user do
    get 'sfn_cb', to: 'pages#sfn_cb'
    get 'command_n_control', to: 'pages#cnc'
    get 'mydb/*any', to: 'pages#welcome'
    get 'mydb', to: 'pages#welcome'
    get 'molecule_moderator', to: 'pages#molecule_moderator'
    get 'converter_admin', to: 'pages#converter_admin'
    get 'generic_elements_admin', to: 'pages#gea'
    get 'generic_segments_admin', to: 'pages#gsa'
    get 'generic_datasets_admin', to: 'pages#gda'
  end

  namespace :users do
    get  'two_factor_auth/request_enable'
    get  'two_factor_auth/request_disable'
    post 'two_factor_auth/verify'
  end

  get 'editor',      to: 'pages#editor'

  # route for the radar oauth callback
  namespace :oauth do
    get 'radar/archive', to: 'radar#archive'
    get 'radar/callback', to: 'radar#callback'
    get 'radar/select', to: 'radar#select'
    post 'radar/select', to: 'radar#select'
    get 'radar/export', to: 'radar#export'

    # OAuth 2.1 authorization server for the MCP endpoint (cf. Oauth::Metadata)
    get 'authorize', to: 'authorizations#new'
    post 'authorize', to: 'authorizations#create'
    post 'token', to: 'tokens#create'
    post 'revoke', to: 'tokens#revoke'
    post 'register', to: 'registrations#create'
  end
  get '.well-known/oauth-protected-resource(/*resource_path)', to: 'oauth/metadata#protected_resource', format: false
  get '.well-known/oauth-authorization-server', to: 'oauth/metadata#authorization_server', format: false

  get 'home', to: 'pages#home'
  get 'about', to: 'pages#about'
  get 'command_n_control', to: 'pages#home'

  get 'admin', to: 'pages#home'

  mount API => '/'

  mount GrapeSwaggerRails::Engine => '/swagger'

  root to: redirect('home')

  get 'test', to: 'pages#test'
end

# rubocop: enable Metrics/BlockLength, Layout/LineLength, Style/FrozenStringLiteralComment
