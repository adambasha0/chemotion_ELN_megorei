# frozen_string_literal: true

require 'open-uri'

module Chemotion
  class VersionAPI < Grape::API
    include Grape::Kaminari

    helpers ParamsHelpers

    helpers do
      # The History entries of +record+, optionally only the AI agent ones; agent details are resolved for the
      # returned page only.
      def versions_page(record)
        versions = Versioning::Fetcher.call(record)
        versions = versions.select { |entry| entry[:agent_action_id] } if params[:agent_only]
        { versions: Versioning::AgentDetails.call(paginate(Kaminari.paginate_array(versions))) }
      end
    end

    namespace :versions do
      after_validation do
        resource = namespace.split('/')[2]
        if resource == 'revert'
          error!('401 Unauthorized', 401) unless VersionRevertPolicy.new(current_user, params[:changes]).allowed?
        else
          error!('401 Unauthorized', 401) unless ElementPolicy.new(current_user,
                                                                   resource.classify.constantize.find(params[:id]))
                                                              .read?
        end
      end
      resource :samples do
        desc 'Return versions of the given sample'

        params do
          requires :id, type: Integer, desc: 'Sample id'
          optional :agent_only, type: Boolean, default: false, desc: 'Only the changes made by AI agents'
        end

        paginate per_page: 10, offset: 0, max_per_page: 100

        route_param :id do
          get do
            versions_page(Sample.with_log_data.find(params[:id]))
          end
        end
      end

      resource :reactions do
        desc 'Return versions of the given reaction'

        params do
          requires :id, type: Integer, desc: 'Reaction id'
          optional :agent_only, type: Boolean, default: false, desc: 'Only the changes made by AI agents'
        end

        paginate per_page: 10, offset: 0, max_per_page: 100

        route_param :id do
          get do
            versions_page(Reaction.with_log_data.find(params[:id]))
          end
        end
      end

      resource :research_plans do
        desc 'Return versions of the given research plan'

        params do
          requires :id, type: Integer, desc: 'Research plan id'
          optional :agent_only, type: Boolean, default: false, desc: 'Only the changes made by AI agents'
        end

        paginate per_page: 10, offset: 0, max_per_page: 100

        route_param :id do
          get do
            versions_page(ResearchPlan.with_log_data.find(params[:id]))
          end
        end
      end

      resource :screens do
        desc 'Return versions of the given screen'

        params do
          requires :id, type: Integer, desc: 'Screen id'
          optional :agent_only, type: Boolean, default: false, desc: 'Only the changes made by AI agents'
        end

        paginate per_page: 10, offset: 0, max_per_page: 100

        route_param :id do
          get do
            versions_page(Screen.with_log_data.find(params[:id]))
          end
        end
      end

      resource :wellplates do
        desc 'Return versions of the given wellplate'

        params do
          requires :id, type: Integer, desc: 'Wellplate id'
          optional :agent_only, type: Boolean, default: false, desc: 'Only the changes made by AI agents'
        end

        paginate per_page: 10, offset: 0, max_per_page: 100

        route_param :id do
          get do
            versions_page(Wellplate.with_log_data.find(params[:id]))
          end
        end
      end

      resource :device_descriptions do
        desc 'Return versions of the given device description'

        params do
          requires :id, type: Integer, desc: 'Device description id'
          optional :agent_only, type: Boolean, default: false, desc: 'Only the changes made by AI agents'
        end

        paginate per_page: 10, offset: 0, max_per_page: 100

        route_param :id do
          get do
            versions_page(DeviceDescription.with_log_data.find(params[:id]))
          end
        end
      end

      resource :revert do
        desc 'Revert selected changes'

        params do
          requires :changes, type: JSON, desc: 'Changes hash'
        end

        post do
          # Subscribers (chemotion_mcp) learn which fields the revert changed; a revert that raises sets :exception.
          ActiveSupport::Notifications.instrument('revert.versioning', changes: params[:changes], user: current_user) do
            Versioning::Reverter.call(params[:changes])
          end
        end
      end
    end
  end
end
