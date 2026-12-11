/* global describe, it, beforeEach, afterEach */
import React from 'react';
import expect from 'expect';
import Enzyme, { shallow } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';

import ReactionDetailsPurification from 'src/apps/mydb/elements/details/reactions/schemeTab/ReactionDetailsPurification';
import Reaction from 'src/models/Reaction';
import UserStore from 'src/stores/alt/stores/UserStore';

Enzyme.configure({ adapter: new Adapter() });

describe('ReactionDetailsPurification with incomplete records', () => {
  // Reaction.buildEmpty reads the current user of the alt UserStore on this branch; leave it as found
  let savedUser;
  beforeEach(() => { savedUser = UserStore.state.currentUser; });
  afterEach(() => { UserStore.state.currentUser = savedUser; });

  it('renders a reaction whose purification is null', () => {
    const reaction = Reaction.buildEmpty();
    reaction.purification = null;

    expect(() => shallow(<ReactionDetailsPurification reaction={reaction} />)).not.toThrow();
  });
});
