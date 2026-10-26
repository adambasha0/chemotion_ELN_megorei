# frozen_string_literal: true

require 'matrix'

module Mcp
  module Tools
    module Doe
      # Ordinary least squares on coded factors (-1 = lowest, +1 = highest tested value), with the standard errors and
      # residual diagnostics of a DoE analysis.
      class LinearModel
        # A model term: one factor, a product of two (interaction), or one factor twice (quadratic).
        Term = Struct.new(:name, :factors) do
          def value(coded)
            factors.map { |index| coded[index] }.reduce(:*)
          end

          def main?
            factors.size == 1
          end
        end

        # A column whose part not explained by the columns before it is below this share of its length is aliased.
        ALIASED = 1e-8

        attr_reader :terms, :aliased, :coefficients, :residuals, :fitted, :df

        # @param candidates [Array<Term>] in the order they enter the model; aliased ones are dropped
        # @param coded [Array<Array<Float>>] coded factor values per run
        # @param response [Array<Float>]
        def initialize(candidates, coded, response)
          @coded = coded
          @response = response
          @terms, @aliased = estimable(candidates)
          @df = response.size - parameters
        end

        def parameters
          terms.size + 1
        end

        def fit
          x = Matrix.rows(@coded.map { |run| row(run) })
          @inverse = (x.transpose * x).inverse
          @coefficients = (@inverse * x.transpose * Vector.elements(@response)).to_a
          @fitted = @coded.map { |run| dot(row(run), @coefficients) }
          @residuals = @response.zip(@fitted).map { |observed, fitted| observed - fitted }
          self
        end

        def sse
          residuals.sum { |residual| residual**2 }
        end

        def mse
          sse / df
        end

        def r_squared
          mean = @response.sum / @response.size
          total = @response.sum { |value| (value - mean)**2 }
          total.positive? ? 1 - (sse / total) : nil
        end

        def adjusted_r_squared
          r2 = r_squared
          r2 && (1 - ((1 - r2) * (@response.size - 1) / df))
        end

        # @return [Array<Float>] the standard error of each coefficient, the intercept first
        def standard_errors
          (0...parameters).map { |index| Math.sqrt(mse * @inverse[index, index]) }
        end

        # @return [Array<Float, nil>] two-sided p-values of the coefficients; nil when the residual error is zero
        def p_values
          standard_errors.zip(coefficients).map do |se, coefficient|
            se.positive? ? Distributions.t_two_sided((coefficient / se).abs, df) : nil
          end
        end

        def predict_value(coded)
          dot(row(coded), coefficients)
        end

        # @return [Array(Float, Float)] the prediction at +coded+ and its standard error
        def predict(coded)
          x = row(coded)
          variance = dot(x, (@inverse * Vector.elements(x)).to_a)
          [dot(x, coefficients), Math.sqrt([mse * variance, 0].max)]
        end

        # Internally studentised residuals; nil for a run the model fits exactly by construction (leverage 1).
        def studentized
          @coded.zip(residuals).map do |run, residual|
            x = row(run)
            room = 1 - dot(x, (@inverse * Vector.elements(x)).to_a)
            room > 1e-10 && mse.positive? ? residual / Math.sqrt(mse * room) : nil
          end
        end

        # Durbin-Watson statistic of the residuals in run order; near 2 without drift.
        def durbin_watson
          return nil if sse.zero?

          residuals.each_cons(2).sum { |previous, current| (current - previous)**2 } / sse
        end

        private

        def row(coded)
          [1.0] + terms.map { |term| term.value(coded) }
        end

        def dot(left, right)
          left.zip(right).sum { |a, b| a * b }
        end

        # Gram-Schmidt over the candidate columns: a term whose column the earlier ones already span is aliased.
        def estimable(candidates)
          basis = [unit(Array.new(@coded.size, 1.0))]
          candidates.partition do |term|
            remainder = basis.reduce(@coded.map { |run| term.value(run) }) do |column, vector|
              projection = dot(column, vector)
              column.zip(vector).map { |value, component| value - (projection * component) }
            end
            norm = Math.sqrt(dot(remainder, remainder))
            next false if norm < ALIASED * Math.sqrt(@coded.size)

            basis << remainder.map { |value| value / norm }
          end
        end

        def unit(column)
          norm = Math.sqrt(dot(column, column))
          column.map { |value| value / norm }
        end
      end
    end
  end
end
