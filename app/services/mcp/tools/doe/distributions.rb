# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Tail probabilities of Student's t and Fisher's F distributions through the regularised incomplete beta
      # function I_x(a, b), evaluated by Lentz's continued fraction (cf. Numerical Recipes, betacf).
      module Distributions
        module_function

        EPSILON = 1e-14
        TINY = 1e-300
        MAX_ITERATIONS = 300

        # @return [Float] P(|T| >= |statistic|) for +freedom+ degrees of freedom
        def t_two_sided(statistic, freedom)
          return 0.0 if statistic.infinite?

          incomplete_beta(freedom / (freedom + (statistic**2)), freedom / 2.0, 0.5)
        end

        # @return [Float] P(F >= ratio) for +numerator+ and +denominator+ degrees of freedom
        def f_upper(ratio, numerator, denominator)
          return 1.0 if ratio <= 0

          incomplete_beta(denominator / (denominator + (numerator * ratio)), denominator / 2.0, numerator / 2.0)
        end

        # The two-sided critical value: P(|T| >= value) = +alpha+, found by bisection.
        def t_critical(freedom, alpha = 0.05)
          low = 0.0
          high = 1e3
          100.times do
            middle = (low + high) / 2
            t_two_sided(middle, freedom) > alpha ? low = middle : high = middle
          end
          (low + high) / 2
        end

        def incomplete_beta(point, alpha, beta)
          return 0.0 if point <= 0
          return 1.0 if point >= 1
          # The fraction converges fast below this point; above it, the symmetry I_x(a, b) = 1 - I_1-x(b, a) applies.
          return 1 - incomplete_beta(1 - point, beta, alpha) if point > (alpha + 1) / (alpha + beta + 2)

          front(point, alpha, beta) * fraction(point, alpha, beta) / alpha
        end

        def front(point, alpha, beta)
          log_beta = Math.lgamma(alpha + beta).first - Math.lgamma(alpha).first - Math.lgamma(beta).first
          Math.exp(log_beta + (alpha * Math.log(point)) + (beta * Math.log(1 - point)))
        end

        def fraction(point, alpha, beta)
          numerator = 1.0
          denominator = 1 / guard(1 - ((alpha + beta) * point / (alpha + 1)))
          result = denominator
          (1..MAX_ITERATIONS).each do |step|
            [even_term(step, point, alpha, beta), odd_term(step, point, alpha, beta)].each do |term|
              denominator = 1 / guard(1 + (term * denominator))
              numerator = guard(1 + (term / numerator))
              result *= denominator * numerator
            end
            break if ((denominator * numerator) - 1).abs < EPSILON
          end
          result
        end

        def even_term(step, point, alpha, beta)
          step * (beta - step) * point / ((alpha + (2 * step) - 1) * (alpha + (2 * step)))
        end

        def odd_term(step, point, alpha, beta)
          -(alpha + step) * (alpha + beta + step) * point / ((alpha + (2 * step)) * (alpha + (2 * step) + 1))
        end

        def guard(value)
          value.abs < TINY ? TINY : value
        end
      end
    end
  end
end
