# frozen_string_literal: true

require 'schmooze'
require 'timeout'

module Chemotion
  # Runs a JS function in a node process through Schmooze. Each call has its own Schmooze instance,
  # and so its own node process: calls do not share state and are safe to run from several threads.
  class MetaSchmooze
    # seconds a call may take, node start included, before its process is killed
    TIMEOUT = 5

    class TimeoutError < StandardError; end

    def self.timeout = TIMEOUT

    attr_reader :schmooze_klass, :root, :env, :schmooze_methods, :schmooze_dependencies

    def initialize(schmooze_methods: {}, schmooze_dependencies: {}, var: {}, root: __dir__, env: {})
      @root = root
      @env = env
      @schmooze_methods = schmooze_methods
      @schmooze_dependencies = schmooze_dependencies
      compose_schmooze_class
      compose_schmooze_methods(var)
    end

    # rubocop:disable Style/OptionalBooleanParameter
    def execute(method, var = {}, recompose_all = false)
      if recompose_all
        compose_schmooze_methods(var)
      elsif var.present?
        var.each { |method_name, v| recompose_schmooze_method(method_name, v) }
      end
      call_and_stop(schmooze_klass.new(root, env), method)
    end
    # rubocop:enable Style/OptionalBooleanParameter

    def recompose_schmooze_method(method_name, var = nil)
      script = schmooze_methods[method_name]
      compose_schmooze_method(method_name, script, var)
    end

    def respond_to_missing?(method, include_private = false)
      super
    end

    def method_missing(method_name, arg = nil)
      var = {}
      var[method_name] = arg
      execute(method_name, var)
    end

    private

    def call_and_stop(schmooze, method)
      seconds = self.class.timeout
      Timeout.timeout(seconds, TimeoutError, "#{self.class.name}##{method} took over #{seconds} s") do
        schmooze.send(method)
      end
    ensure
      stop_process(schmooze)
    end

    # Schmooze leaves its node process running until the instance is garbage collected (finalizer),
    # so every call would leave an idle process behind. Stop it now: a process that got its answer
    # exits when its stdin closes; one that hangs (timeout) is killed.
    def stop_process(schmooze)
      thread = schmooze.instance_variable_get(:@_schmooze_process_thread)
      return unless thread

      ObjectSpace.undefine_finalizer(schmooze)
      %i[@_schmooze_stdin @_schmooze_stdout @_schmooze_stderr].each { |io| schmooze.instance_variable_get(io).close }
      return if thread.join(1)

      Process.kill('KILL', thread.pid)
      thread.join
    rescue Errno::ESRCH
      nil
    end

    def compose_schmooze_class
      @schmooze_klass = Class.new(Schmooze::Base) do
        # dependencies schmooze_dependencies
      end
      @schmooze_klass.send(:dependencies, schmooze_dependencies)
    end

    def compose_schmooze_methods(var = {})
      schmooze_methods.each do |method_name, script|
        compose_schmooze_method(method_name, script, var[method_name])
      end
    end

    def compose_schmooze_method(method_name, script, var = nil)
      case script
      when String
        schmooze_klass.send(:method, method_name, script)
      when Proc
        schmooze_klass.send(:method, method_name, script[var])
      end
    end
  end
end
