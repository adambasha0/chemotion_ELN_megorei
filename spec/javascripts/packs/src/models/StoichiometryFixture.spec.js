/* global describe, it, after */
// Pins spec/fixtures/mcp/stoichiometry.json to the frontend's amount arithmetic; the MCP server's Ruby port
// (app/services/mcp/stoichiometry.rb) is pinned to the same file. WRITE_STOICHIOMETRY_FIXTURE=1 rewrites it.
import expect from 'expect';
import fs from 'fs';
import path from 'path';

// The component first: importing Sample before it breaks a circular import.
import ReactionDetailsScheme from 'src/apps/mydb/elements/details/reactions/schemeTab/ReactionDetailsScheme';
import Sample from 'src/models/Sample';

const FIXTURE = path.resolve('spec/fixtures/mcp/stoichiometry.json');
const fixture = JSON.parse(fs.readFileSync(FIXTURE, 'utf8'));
const write = Boolean(process.env.WRITE_STOICHIOMETRY_FIXTURE);

// Stands in for the component: the methods below only call these on it.
const scheme = {
  triggerNotification() {},
  warnIfMixtureMassExceeded() {},
};
const { prototype } = ReactionDetailsScheme;
const GROUPS = {
  starting_material: 'starting_materials', reactant: 'reactants', solvent: 'solvents', product: 'products',
};

function buildSample(input) {
  const sample = Sample.buildEmpty(0);
  sample.id = input.id;
  sample.molecule = { molecular_weight: input.molecular_weight };
  if (input.purity != null) sample.purity = input.purity;
  if (input.density != null) sample.density = input.density;
  if (input.molarity != null) sample.molarity_value = input.molarity;
  sample.coefficient = input.coefficient || 1;
  sample.amountType = input.role === 'product' ? 'real' : 'target';
  sample.amount_value = input.value;
  sample.amount_unit = input.unit || 'g';
  return sample;
}

const number = (value) => (Number.isFinite(value) ? value : null);

function computeCase(testCase) {
  const { materials } = testCase;
  const samples = materials.map(buildSample);
  const reference = samples[materials.findIndex((input) => input.reference)];
  materials.forEach((input, index) => {
    if (input.equivalent == null) return;
    prototype.handleEquivalentBasedAmountUpdate.call(scheme, samples[index], input.equivalent * reference.amount_mol);
  });
  materials.forEach((input, index) => {
    if (input.role === 'product') return;
    prototype.updatedSamplesForReferenceChange.call(scheme, [samples[index]], reference, GROUPS[input.role]);
  });
  if (testCase.scale) {
    // Locked equivalents: a new reference amount rescales every other starting material, reactant and solvent.
    reference.amount_value = testCase.scale.value;
    reference.amount_unit = testCase.scale.unit;
    materials.forEach((input, index) => {
      if (input.reference || input.role === 'product') return;
      const sample = samples[index];
      prototype.handleEquivalentBasedAmountUpdate.call(scheme, sample, sample.equivalent * reference.amount_mol);
    });
  }

  return Object.fromEntries(samples.map((sample, index) => {
    const input = materials[index];
    // A material without an amount has none to compare; the frontend would show 0.
    const values = input.value == null && input.equivalent == null ? {} : {
      amount_g: number(sample.amount_g), amount_l: number(sample.amount_l), amount_mol: number(sample.amount_mol),
    };
    if (input.role === 'product') {
      sample.calculateMaxAmount(reference);
      values.max_amount_g = number(sample.maxAmount);
      if (input.value != null) {
        const ratio = sample.coefficient / reference.coefficient;
        values.yield = number(prototype.calculateEquivalentForProduct.call(scheme, sample, reference, ratio).equivalent);
      }
    } else {
      values.equivalent = number(sample.equivalent);
    }
    return [input.id, values];
  }));
}

describe('Stoichiometry fixture of the MCP server', () => {
  fixture.cases.forEach((testCase) => {
    it(testCase.name, () => {
      const actual = computeCase(testCase);
      if (write) {
        // eslint-disable-next-line no-param-reassign
        testCase.expected = actual;
        return;
      }
      expect(Object.keys(actual)).toEqual(Object.keys(testCase.expected));
      Object.entries(testCase.expected).forEach(([id, values]) => {
        Object.entries(values).forEach(([key, value]) => {
          if (value === null) {
            expect(actual[id][key]).toBe(null);
          } else {
            expect(actual[id][key]).toBeCloseTo(value, 12);
          }
        });
      });
    });
  });

  after(() => {
    if (write) fs.writeFileSync(FIXTURE, `${JSON.stringify(fixture, null, 2)}\n`);
  });
});
