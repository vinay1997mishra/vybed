import 'package:country_picker/country_picker.dart';
import 'package:material_ui/material_ui.dart';

/// Country picker sheet (2026-12-07): same list + search as the
/// `country_picker` package, but built with the app's own widgets so the
/// sheet actually opens. Data comes from the package's [CountryService].
/// Shared by login and Edit Profile (was a private class in login_screen).
class CountryPickerSheet extends StatefulWidget {
  const CountryPickerSheet({super.key, required this.onSelect});

  final ValueChanged<Country> onSelect;

  @override
  State<CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<CountryPickerSheet> {
  final _searchController = TextEditingController();
  late final List<Country> _all = CountryService().getAll();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final visible = query.isEmpty
        ? _all
        : _all
              .where(
                (country) =>
                    country.name.toLowerCase().contains(query) ||
                    country.countryCode.toLowerCase().contains(query) ||
                    country.phoneCode.contains(query),
              )
              .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  labelText: 'Search country',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final country = visible[index];
                  return ListTile(
                    leading: Text(
                      country.flagEmoji,
                      style: const TextStyle(fontSize: 24),
                    ),
                    title: Text(country.name),
                    trailing: Text('+${country.phoneCode}'),
                    onTap: () => widget.onSelect(country),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
