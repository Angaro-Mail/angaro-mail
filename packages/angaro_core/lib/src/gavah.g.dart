// Erzeugt von tools/gavah/make.mjs aus tools/gavah/registry.json – nicht von Hand ändern.
typedef GavahOrg = ({String id, String name, String industry, List<String> names, List<String> tokens, List<String> domains, String checked});

const List<GavahOrg> gavahOrgs = [
  (id: 'raiffeisen', name: 'Raiffeisen', industry: 'bank', names: ['raiffeisen', 'raiffeisenbank', 'raiffeisen bank', 'mein elba'], tokens: ['raiffeisen'], domains: ['raiffeisen.at', 'rbinternational.com'], checked: '2026-12-30'),
  (id: 'erste', name: 'Erste Bank und Sparkassen', industry: 'bank', names: ['erste bank', 'erste bank und sparkassen', 'erstebank'], tokens: ['erstebank'], domains: ['sparkasse.at', 'erstebank.at', 'erstegroup.com'], checked: '2026-12-30'),
  (id: 'bankaustria', name: 'Bank Austria', industry: 'bank', names: ['bank austria', 'unicredit bank austria'], tokens: ['bankaustria'], domains: ['bankaustria.at', 'unicreditgroup.eu'], checked: '2026-12-30'),
  (id: 'bawag', name: 'BAWAG', industry: 'bank', names: ['bawag', 'bawag p.s.k.', 'bawag psk', 'easybank'], tokens: ['bawag', 'easybank'], domains: ['bawag.at', 'bawagpsk.com', 'bawaggroup.com', 'easybank.at'], checked: '2026-12-30'),
  (id: 'oberbank', name: 'Oberbank', industry: 'bank', names: ['oberbank'], tokens: ['oberbank'], domains: ['oberbank.at'], checked: '2026-12-30'),
  (id: 'bank99', name: 'bank99', industry: 'bank', names: ['bank99'], tokens: ['bank99'], domains: ['bank99.at'], checked: '2026-12-30'),
  (id: 'cardcomplete', name: 'card complete', industry: 'bank', names: ['card complete', 'cardcomplete'], tokens: ['cardcomplete'], domains: ['cardcomplete.com'], checked: '2026-12-30'),
  (id: 'paylife', name: 'PayLife', industry: 'bank', names: ['paylife'], tokens: ['paylife'], domains: ['paylife.at'], checked: '2026-12-30'),
  (id: 'post', name: 'Österreichische Post', industry: 'parcel', names: ['osterreichische post', 'post ag', 'post.at'], tokens: [], domains: ['post.at'], checked: '2026-12-30'),
  (id: 'orfbeitrag', name: 'ORF-Beitrags Service', industry: 'government', names: ['orf-beitrag', 'orf beitrag', 'orf-beitrags service', 'orf beitragsservice'], tokens: ['orfbeitrag', 'orf-beitrag'], domains: ['beitrag.at', 'orf.at'], checked: '2026-12-30'),
  (id: 'finanzonline', name: 'FinanzOnline (BMF)', industry: 'government', names: ['finanzonline', 'finanz online', 'bundesministerium fur finanzen', 'finanzamt osterreich'], tokens: ['finanzonline'], domains: ['bmf.gv.at'], checked: '2026-12-30'),
  (id: 'idaustria', name: 'ID Austria', industry: 'government', names: ['id austria', 'id-austria', 'a-trust', 'digitales amt'], tokens: ['idaustria', 'id-austria', 'a-trust', 'atrust'], domains: ['oesterreich.gv.at', 'id-austria.gv.at', 'ida.gv.at', 'a-trust.at'], checked: '2026-12-30'),
  (id: 'oesterreichgv', name: 'oesterreich.gv.at', industry: 'government', names: ['oesterreich.gv.at', 'osterreich.gv.at'], tokens: [], domains: ['oesterreich.gv.at'], checked: '2026-12-30'),
  (id: 'oegk', name: 'Österreichische Gesundheitskasse', industry: 'government', names: ['ogk', 'oegk', 'osterreichische gesundheitskasse'], tokens: ['oegk', 'gesundheitskasse'], domains: ['gesundheitskasse.at', 'sozialversicherung.at'], checked: '2026-12-30'),
  (id: 'wko', name: 'Wirtschaftskammer (WKO)', industry: 'government', names: ['wko', 'wirtschaftskammer', 'wirtschaftskammer osterreich'], tokens: [], domains: ['wko.at'], checked: '2026-12-30'),
  (id: 'a1', name: 'A1', industry: 'telecom', names: ['a1', 'a1 telekom', 'a1 telekom austria'], tokens: [], domains: ['a1.net', 'a1.group'], checked: '2026-12-30'),
  (id: 'magenta', name: 'Magenta / Deutsche Telekom', industry: 'telecom', names: ['magenta telekom'], tokens: [], domains: ['magenta.at', 't-mobile.at', 'telekom.de', 'telekom.com'], checked: '2026-12-30'),
  (id: 'oebb', name: 'ÖBB', industry: 'transport', names: ['obb', 'oebb', 'osterreichische bundesbahnen'], tokens: ['oebb'], domains: ['oebb.at'], checked: '2026-12-30'),
  (id: 'asfinag', name: 'ASFINAG', industry: 'transport', names: ['asfinag'], tokens: ['asfinag'], domains: ['asfinag.at'], checked: '2026-12-30'),
  (id: 'willhaben', name: 'willhaben', industry: 'retail', names: ['willhaben'], tokens: ['willhaben'], domains: ['willhaben.at'], checked: '2026-12-30'),
];
