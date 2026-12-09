import 'dart:typed_data';

import 'package:country_picker/country_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../app/app_state.dart';
import '../i18n/vybed_localization.dart';
import '../ui/tinni_style.dart';
import 'legal_policy_screen.dart';
import '../utils/nav_guard.dart';
import '../widgets/country_picker_sheet.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.state});

  final AppState state;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _nameController = TextEditingController();
  final _picker = ImagePicker();

  DateTime? _dateOfBirth;
  Country? _selectedCountry;
  String? _selectedGender;
  String _selectedLanguage = 'English';
  Uint8List? _avatarBytes;
  String _avatarExtension = 'jpg';
  String _avatarContentType = 'image/jpeg';
  bool _savingProfile = false;
  bool _agreedToTerms = false;

  AppState get state => widget.state;

  String _t(String key) => darkVibeXText(_selectedLanguage, key);
  bool get _showProfileForm => state.needsProfileSetup;

  @override
  void initState() {
    super.initState();
    _hydrateProfileFields();
  }

  void _hydrateProfileFields() {
    final savedName = state.displayName.trim();
    if (_nameController.text.trim().isEmpty &&
        savedName.isNotEmpty &&
        savedName != 'VybeD User') {
      _nameController.text = savedName;
    }
    final savedDob = DateTime.tryParse(state.dateOfBirth?.trim() ?? '');
    if (_dateOfBirth == null) {
      _dateOfBirth = savedDob ?? _defaultDateOfBirthFor21Plus();
    }
    final savedCountryCode = state.countryCode.trim();
    if (_selectedCountry == null && savedCountryCode.isNotEmpty) {
      _selectedCountry = CountryParser.tryParseCountryCode(savedCountryCode);
    }
    final savedGender = state.gender.trim().toLowerCase();
    if (_selectedGender == null &&
        const <String>{'male', 'female'}.contains(savedGender)) {
      _selectedGender = savedGender;
    }
    final savedLanguage = state.languagePreference.value.trim();
    if (darkVibeXIsSupportedLanguage(savedLanguage)) {
      _selectedLanguage = savedLanguage;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  DateTime _defaultDateOfBirthFor21Plus() {
    final now = DateTime.now();
    return DateTime(now.year - 21, now.month, now.day);
  }

  String get _dobLabel {
    final value = _dateOfBirth;
    if (value == null) return _t('dob');
    final day = value.day.toString().padLeft(2, '0');
    final month = value.month.toString().padLeft(2, '0');
    return '$day/$month/${value.year}';
  }

  String get _dobApiValue {
    final value = _dateOfBirth;
    if (value == null) return '';
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '${value.year}-$month-$day';
  }

  Future<void> _pickAvatar() async {
    final source = await NavGuard.showSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (context) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const TinniGlowIcon(icon: Icons.photo_library_rounded),
              title: Text(_t('gallery')),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const TinniGlowIcon(icon: Icons.photo_camera_rounded),
              title: Text(_t('camera')),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ],
        ),
      ),
      ),
    );
    if (source == null) return;

    final file = await _picker.pickImage(
      source: source,
      imageQuality: 72,
      maxWidth: 768,
      maxHeight: 768,
    );
    if (file == null) return;

    final ext = file.name.split('.').last.toLowerCase();
    final contentType = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'jpg' || 'jpeg' => 'image/jpeg',
      _ => null,
    };
    if (contentType == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t('choose_photo'))),
        );
      }
      return;
    }

    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _avatarBytes = bytes;
      _avatarExtension = ext == 'jpeg' ? 'jpg' : ext;
      _avatarContentType = contentType;
    });
  }

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final selected = await NavGuard.showDatePicker(
      context: context,
      initialDate: _dateOfBirth ?? _defaultDateOfBirthFor21Plus(),
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year, now.month, now.day),
      helpText: _t('select_dob'),
    );
    if (selected != null && mounted) {
      setState(() => _dateOfBirth = selected);
    }
  }

  void _pickCountry() {
    // Country picker fix (2026-12-07): the `country_picker` package opens
    // its sheet with real flutter/material widgets, but this app runs on
    // the `material_ui` fork — the package sheet never opens on tap.
    // Build the sheet with the app's own widgets and the package's
    // country data instead.
    NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => CountryPickerSheet(
        onSelect: (country) {
          Navigator.of(sheetContext).pop();
          if (!mounted) return;
          setState(() => _selectedCountry = country);
        },
      ),
    );
  }

  bool _validateProfile() {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('enter_name'))),
      );
      return false;
    }
    if (_dateOfBirth == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('select_dob_error'))),
      );
      return false;
    }
    if (_selectedCountry == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('select_country'))),
      );
      return false;
    }
    if (_selectedGender == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('select_gender'))),
      );
      return false;
    }
    if (!darkVibeXIsSupportedLanguage(_selectedLanguage)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('select_language'))),
      );
      return false;
    }
    return true;
  }

  Future<void> _finishProfile() async {
    if (!_validateProfile() || state.signingIn || _savingProfile) return;
    if (mounted) setState(() => _savingProfile = true);
    try {
      final country = _selectedCountry!;
      final saved = await state.completeLoginProfile(
        name: _nameController.text.trim(),
        dateOfBirthValue: _dobApiValue,
        countryCodeValue: country.countryCode,
        countryNameValue: country.name,
        flagEmojiValue: country.flagEmoji,
        genderValue: _selectedGender,
        languageValue: _selectedLanguage,
        avatarBytes: _avatarBytes,
        avatarExtension: _avatarExtension,
        avatarContentType: _avatarContentType,
      );
      if (!saved && mounted && state.authError != null) {
        _notice(state.authError!);
      }
    } catch (error) {
      _notice(_t('profile_save_failed'));
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _googleLogin() async {
    if (state.signingIn || _savingProfile) return;
    debugPrint('[CRASH-PROBE] Google button tapped, starting sign-in');
    final ok = await state.signInWithGoogle();
    debugPrint(
      '[CRASH-PROBE] signInWithGoogle returned '
      'ok=$ok needsProfileSetup=${state.needsProfileSetup}',
    );
    if (ok && state.needsProfileSetup && mounted) {
      _hydrateProfileFields();
      setState(() {});
    }
  }

  void _notice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text.replaceAll('_', ' '))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = state.signingIn || _savingProfile;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: TinniBackground(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: state,
            builder: (context, _) => Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    children: [
                      const Text(
                        'VybeD',
                        style: TextStyle(
                          color: TinniPalette.gold,
                          fontSize: 32,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.6,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _showProfileForm
                            ? _t('complete_profile')
                            : _t('login_subtitle'),
                        style: const TextStyle(
                          color: TinniPalette.muted,
                          fontSize: 12,
                        ),
                      ),
                      if (_showProfileForm) ...[
                      const SizedBox(height: 22),
                      GestureDetector(
                        onTap: busy ? null : _pickAvatar,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 98,
                              height: 98,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: TinniPalette.brightGold,
                                  width: 2,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x55D09A0A),
                                    blurRadius: 16,
                                  ),
                                ],
                              ),
                              child: CircleAvatar(
                                backgroundColor: TinniPalette.panel2,
                                backgroundImage: _avatarBytes == null
                                    ? null
                                    : MemoryImage(_avatarBytes!),
                                child: _avatarBytes == null
                                    ? const Icon(
                                        Icons.person_rounded,
                                        size: 46,
                                        color: TinniPalette.gold,
                                      )
                                    : null,
                              ),
                            ),
                            const Positioned(
                              right: -2,
                              bottom: 2,
                              child: CircleAvatar(
                                radius: 16,
                                backgroundColor: TinniPalette.gold,
                                child: Icon(
                                  Icons.camera_alt_rounded,
                                  size: 17,
                                  color: Colors.black,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _t('tap_to_add_dp'),
                        style: TextStyle(
                          color: TinniPalette.muted,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 18),
                      TinniPanel(
                        child: Column(
                          children: [
                            TextField(
                              controller: _nameController,
                              textInputAction: TextInputAction.next,
                              maxLength: 60,
                              decoration: InputDecoration(
                                labelText: _t('name'),
                                prefixIcon: Icon(Icons.badge_rounded),
                                counterText: '',
                              ),
                            ),
                            const SizedBox(height: 12),
                            InkWell(
                              key: const Key('create-id-date-of-birth'),
                              onTap: busy ? null : _pickDateOfBirth,
                              borderRadius: BorderRadius.circular(12),
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  labelText: _t('dob'),
                                  prefixIcon: Icon(Icons.cake_rounded),
                                  suffixIcon: Icon(Icons.calendar_month_rounded),
                                ),
                                child: Text(
                                  _dobLabel,
                                  style: TextStyle(
                                    color: _dateOfBirth == null
                                        ? TinniPalette.muted
                                        : TinniPalette.cream,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            InkWell(
                              key: const Key('create-id-country'),
                              onTap: busy ? null : _pickCountry,
                              borderRadius: BorderRadius.circular(12),
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  labelText: _t('country'),
                                  prefixIcon: Icon(Icons.public_rounded),
                                  suffixIcon: Icon(Icons.arrow_drop_down_rounded),
                                ),
                                child: Text(
                                  _selectedCountry == null
                                      ? _t('choose_country')
                                      : '${_selectedCountry!.flagEmoji} ${_selectedCountry!.name}',
                                  style: TextStyle(
                                    color: _selectedCountry == null
                                        ? TinniPalette.muted
                                        : TinniPalette.cream,
                                    fontWeight: _selectedCountry == null
                                        ? FontWeight.w500
                                        : FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: ChoiceChip(
                                    key: const Key('create-id-gender-male'),
                                    label: Text(_t('male')),
                                    selected: _selectedGender == 'male',
                                    onSelected: busy
                                        ? null
                                        : (_) => setState(
                                              () => _selectedGender = 'male',
                                            ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ChoiceChip(
                                    key: const Key('create-id-gender-female'),
                                    label: Text(_t('female')),
                                    selected: _selectedGender == 'female',
                                    onSelected: busy
                                        ? null
                                        : (_) => setState(
                                              () => _selectedGender = 'female',
                                            ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: busy
                              ? null
                              : () => NavGuard.push(context, 
                                    MaterialPageRoute<void>(
                                      builder: (_) => const LegalPolicyScreen(),
                                    ),
                                  ),
                          child: Text(_t('read_terms')),
                        ),
                      ),
                      CheckboxListTile(
                        key: const Key('create-id-agree-terms'),
                        contentPadding: EdgeInsets.zero,
                        value: _agreedToTerms,
                        onChanged: busy
                            ? null
                            : (value) => setState(
                                  () => _agreedToTerms = value ?? false,
                                ),
                        title: Text(
                          _t('agree_terms'),
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: FilledButton.icon(
                          key: const Key('complete-profile-button'),
                          onPressed:
                              busy || !_agreedToTerms ? null : _finishProfile,
                          icon: _savingProfile
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              : const Icon(Icons.check_circle_outline_rounded),
                          label: Text(_t('save_profile')),
                        ),
                      ),
                      ],
                      if (!_showProfileForm) ...[
                      const SizedBox(height: 18),
                      TinniPanel(
                        child: DropdownButtonFormField<String>(
                          key: const Key('login-language-selector'),
                          initialValue: _selectedLanguage,
                          decoration: InputDecoration(
                            labelText: _t('language'),
                            prefixIcon: Icon(Icons.language_rounded),
                          ),
                          items: darkVibeXSupportedLanguages
                              .map(
                                (language) => DropdownMenuItem<String>(
                                  value: language,
                                  child: Text(language),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: busy
                              ? null
                              : (value) async {
                                  if (value == null) return;
                                  setState(() => _selectedLanguage = value);
                                  await state.saveLoginLanguagePreference(value);
                                },
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: FilledButton.icon(
                          onPressed: busy ? null : _googleLogin,
                          icon: busy
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              : const Icon(Icons.login_rounded),
                          label: Text(_t('continue_google')),
                        ),
                      ),
                      ],
                      if (state.authError != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: TinniPalette.danger.withValues(alpha: .14),
                            border: Border.all(
                              color: TinniPalette.danger.withValues(alpha: .55),
                            ),
                          ),
                          child: Text(
                            state.authError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFFFF8D8D),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Text(
                        _t('login_footer'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: TinniPalette.muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
