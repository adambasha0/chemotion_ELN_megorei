import React from 'react';
import expect from 'expect';
import { describe, it, afterEach } from 'mocha';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
// RootStore before the component, see ElementCollectionLabels.spec.js.
import { StoreContext } from 'src/stores/mobx/RootStore';
import ComputedPropsGraphContainer from 'src/components/computedProps/ComputedPropsGraphContainer';
import UserStore from 'src/stores/alt/stores/UserStore';

Enzyme.configure({ adapter: new Adapter() });

const graphData = [{ name: 'S1', svgPath: '', props: { lumo: -1, mean_abs_potential: 20 } }];

// the profile comes from the alt UserStore on this branch
const mountGraph = (computedProps) => {
  sinon.stub(UserStore, 'getState').returns({ profile: { data: { computed_props: computedProps } } });
  return mount(
    <StoreContext.Provider value={{}}>
      <ComputedPropsGraphContainer show graphData={graphData} />
    </StoreContext.Provider>
  );
};

// PUT /profiles takes computed_props.graph_templates as a list of any hashes.
describe('ComputedPropsGraphContainer with graph templates of other shapes', () => {
  afterEach(() => sinon.restore());

  [
    { graph_templates: [{ name: 'T', referencePoints: {} }] },
    { graph_templates: [{ name: 'T', referencePoints: 'x' }] },
    { graph_templates: [{ name: 'T', referencePoints: [null, { x: 1, y: 2 }] }] },
    { graph_templates: [{ name: 'T' }], cur_template_idx: 4 },
  ].forEach((computedProps) => {
    it(`draws the graph of ${JSON.stringify(computedProps)}`, () => {
      const wrapper = mountGraph(computedProps);

      expect(wrapper.find('ComputedPropsGraph').length).toBe(1);
      wrapper.unmount();
    });
  });

  it('draws the reference points of a stored template', () => {
    const wrapper = mountGraph({ graph_templates: [{ name: 'T', referencePoints: [{ x: 1, y: 2 }] }] });

    expect(wrapper.find('ComputedPropsGraph').prop('referencePoints')).toEqual([{ x: 1, y: 2 }]);
    wrapper.unmount();
  });
});
