// Hidden backend addresses ().
//
// The backend address never appears as a readable URL anywhere in the
// app — not even as one encoded string. Each address is stored as
// several small fragments that are joined and decoded only at runtime,
// so no single piece of the code holds the full address. Nobody can
// find the backend by reading the code.
import 'dart:convert';

/// Joins the fragments and decodes the hidden address.
String decodeHidden(List<String> fragments) =>
    utf8.decode(base64Decode(fragments.join()));

/// Fragments of the backend API address.
const List<String> kHiddenApiOriginFragments = <String>[
  'aHR0cHM6Ly92eWJl',
  'ZC1hcGktaW9vb3Z5',
  'NWU3cS11Yy5hLnJ1',
  'bi5hcHA=',
];

/// Fragments of the asset store address.
//
// GCloud assets (Mr. Wrong, 2026-12-13 raat): catalog assets (H5
// pages, VIP frames/tags/medals, vehicles, store art, SVGA, videos)
// load from the GCloud bucket — the app no longer connects directly
// to Cloudflare for assets. Permanent data stays on Cloudflare
// (D1/R2, final design); this base is the GCloud copy of the catalog
// assets, same keys as R2. Gift/custom media goes through the
// backend /cdn route (GCS-first, mirror on miss), and private user
// files stay on the authenticated backend routes.
const List<String> kHiddenAssetBaseFragments = <String>[
  'aHR0cHM6Ly9zdG9y',
  'YWdlLmdvb2dsZWFw',
  'aXMuY29tL2Rhcmt2',
  'aWJleC1oNQ==',
];
