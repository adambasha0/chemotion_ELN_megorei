import React from 'react';
import ReactDOM from 'react-dom';
import OauthConsent from 'src/apps/oauthConsent/OauthConsent';

document.addEventListener('DOMContentLoaded', () => {
  const domElement = document.getElementById('OauthConsent');
  if (domElement) ReactDOM.render(<OauthConsent {...JSON.parse(domElement.dataset.props)} />, domElement);
});
