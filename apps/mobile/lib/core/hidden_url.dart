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
// Worker auth (Vinay, 2026-12-03): assets NO LONGER load from the public
// R2 URL — the R2 bucket is private. Assets load ONLY through the Worker
// at /assets/<secret>/..., so nobody can find or open R2 directly. The
// secret is a path segment, so every URL built from this base (H5 pages,
// images, SVGA, videos) carries it automatically — including relative
// asset URLs inside H5 pages.
const List<String> kHiddenAssetBaseFragments = <String>[
  'aHR0cHM6Ly9kYXJr',
  'dmliZXgtYXBpLm1p',
  'c2hyYWppaTc5OTEu',
  'd29ya2Vycy5kZXYv',
  'YXNzZXRzLzk3OTMz',
  'MGI4M2ViMGRkNTY3',
  'NTUzZjk4YWNkNGMz',
  'N2Fh',
];
