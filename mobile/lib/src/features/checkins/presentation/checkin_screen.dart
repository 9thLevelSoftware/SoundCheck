import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/error/failures.dart';
import '../../../core/providers/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/services/location_service.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../domain/nearby_event.dart';
import '../domain/vibe_tag.dart';
import 'providers/checkin_providers.dart';
import 'event_check_in.dart';
import '../../../shared/utils/a11y_utils.dart';
import '../../bands/domain/band.dart';
import '../../venues/domain/venue.dart';
import '../../sharing/presentation/celebration_screen.dart';
import '../../../shared/utils/distance_formatter.dart';

/// Check-in Screen - Event-first quick-tap flow
///
/// Flow: GPS auto-suggest nearby events -> single tap check-in -> optional rating enrichment
/// Fallback: manual band+venue search for backward compat
class CheckInScreen extends ConsumerStatefulWidget {
  const CheckInScreen({super.key, this.bandId, this.bandName});

  /// The band to check in to, when opened from its page.
  final String? bandId;
  final String? bandName;

  @override
  ConsumerState<CheckInScreen> createState() => _CheckInScreenState();
}

enum _ScreenState { events, manual }

class _CheckInScreenState extends ConsumerState<CheckInScreen> {
  _ScreenState _screenState = _ScreenState.events;

  /// List every show nearby, not only those of the band this page opened with.
  bool _showAllEvents = false;
  String? _checkingInEventId;
  Position? _cachedPosition;

  // Manual check-in state (legacy fallback)
  final TextEditingController _bandSearchController = TextEditingController();
  final TextEditingController _venueSearchController = TextEditingController();
  final TextEditingController _commentController = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();
  String? _selectedBandId;
  String? _selectedBandName;
  String? _selectedVenueId;
  String? _selectedVenueName;
  double _rating = 0;
  final Set<String> _selectedVibes = {};
  bool _isSearchingBand = true;
  final List<XFile> _selectedImages = [];
  static const int _maxImages = 4;

  @override
  void initState() {
    super.initState();
    _cachePosition();
    if (widget.bandId != null && widget.bandName != null) {
      _selectedBandId = widget.bandId;
      _selectedBandName = widget.bandName;
      _isSearchingBand = false;
    }
  }

  Future<void> _cachePosition() async {
    _cachedPosition = await LocationService.getCurrentPosition();
  }

  @override
  void dispose() {
    _bandSearchController.dispose();
    _venueSearchController.dispose();
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _checkInToEvent(NearbyEvent event) async {
    setState(() => _checkingInEventId = event.id);
    await checkInToEvent(context, ref, event, position: _cachedPosition);
    if (mounted) setState(() => _checkingInEventId = null);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Close',
          onPressed: () => context.pop(),
        ),
        title: const BrandLogoImage(
          height: 36,
          semanticLabel: 'SoundCheck check-in',
        ),
        centerTitle: true,
      ),
      body: BrandGradientBackground(
        heroAsset: AppTheme.checkInBackdropAsset,
        heroOpacity: 0.54,
        child: switch (_screenState) {
          _ScreenState.events => _buildEventList(),
          _ScreenState.manual => _buildManual(),
        },
      ),
    );
  }

  // ======== EVENT-FIRST FLOW ========

  Widget _buildManual() =>
      _isSearchingBand ? _buildBandSearch() : _buildCheckInForm();

  Widget _buildEventList() {
    final nearbyEventsAsync = ref.watch(nearbyEventsProvider);

    return nearbyEventsAsync.when(
      data: (nearby) {
        final bandId = _showAllEvents ? null : widget.bandId;
        final events = bandId == null
            ? nearby
            : [
                for (final event in nearby)
                  if (event.lineup?.any((slot) => slot.bandId == bandId) ??
                      event.bandId == bandId)
                    event,
              ];
        // The band has no listed show here, so only the venue is missing.
        if (bandId != null && events.isEmpty) return _buildManual();
        if (events.isEmpty) {
          return _buildEmptyState(
            title: 'No shows near you right now',
            message:
                'At a show that is not listed? Check in manually with the band and venue.',
            actionLabel: 'Look again',
            onAction: () => ref.invalidate(nearbyEventsProvider),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppTheme.voltLime,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Shows near you',
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            // Event list
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: events.length,
                itemBuilder: (context, index) {
                  return _EventCard(
                    event: events[index],
                    isCheckingIn: _checkingInEventId == events[index].id,
                    onCheckIn: () => _checkInToEvent(events[index]),
                  );
                },
              ),
            ),

            // Manual check-in fallback
            Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      _screenState = _ScreenState.manual;
                      _isSearchingBand = true;
                    });
                  },
                  child: const Text(
                    "Can't find your show? Check in manually",
                    style: TextStyle(
                      color: AppTheme.textTertiary,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      loading: () => const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: AppTheme.voltLime),
            SizedBox(height: 16),
            Text(
              'Finding shows near you...',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 16),
            ),
          ],
        ),
      ),
      error: (error, stack) => error is LocationFailure
          ? _buildLocationNeededState()
          : _buildEmptyState(
              title: "We couldn't load shows near you",
              message: error is Failure
                  ? error.message
                  : 'Something went wrong. Please try again.',
              actionLabel: 'Try again',
              onAction: () => ref.invalidate(nearbyEventsProvider),
            ),
    );
  }

  Widget _buildLocationNeededState() => _buildEmptyState(
    title: 'Where are you?',
    message:
        'SoundCheck needs your location to find the show you are at. You can also check in manually.',
    actionLabel: 'Use my location',
    onAction: _enableLocation,
  );

  Future<void> _enableLocation() async {
    try {
      // First check if location services are enabled at all
      final serviceEnabled = await LocationService.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Location services are disabled. Please enable GPS in your device settings.',
              ),
            ),
          );
          await LocationService.openLocationSettings();
        }
        return;
      }

      // Check current permission
      final currentPerm = await LocationService.checkPermission();
      if (currentPerm == LocationPermission.deniedForever) {
        // Must open app settings — Android won't show dialog again
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Opening app settings — please enable Location permission.',
              ),
            ),
          );
        }
        await LocationService.openAppSettings();
        // After returning from settings, re-check
        if (mounted) {
          final newPerm = await LocationService.checkPermission();
          if (LocationService.hasPermission(newPerm)) {
            ref.invalidate(nearbyEventsProvider);
          }
        }
        return;
      }

      final perm = await LocationService.requestPermission();
      if (LocationService.hasPermission(perm) && mounted) {
        ref.invalidate(nearbyEventsProvider);
      } else if (perm == LocationPermission.deniedForever && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location permission denied. Please enable it in app settings.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not get your location. Please try again.'),
          ),
        );
      }
    }
  }

  Widget _buildEmptyState({
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Column(
      children: [
        Expanded(
          child: FlashEmptyState(
            title: title,
            message: message,
            actionLabel: actionLabel,
            onAction: onAction,
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: TextButton(
              onPressed: () {
                setState(() {
                  _screenState = _ScreenState.manual;
                  _isSearchingBand = true;
                });
              },
              child: const Text('Check in manually'),
            ),
          ),
        ),
      ],
    );
  }

  // ======== MANUAL CHECK-IN (FALLBACK) ========

  bool get _canSubmitManual =>
      _selectedBandId != null &&
      _selectedVenueId != null &&
      !_isSubmittingManual;

  bool _isSubmittingManual = false;

  Future<void> _submitManualCheckIn() async {
    if (!_canSubmitManual) return;

    setState(() => _isSubmittingManual = true);

    final position =
        _cachedPosition ?? await LocationService.getCurrentPosition();

    final notifier = ref.read(createManualCheckInProvider.notifier);
    final checkIn = await notifier.submit(
      bandId: _selectedBandId!,
      venueId: _selectedVenueId!,
      rating: _rating > 0 ? _rating : null,
      comment: _commentController.text.isNotEmpty
          ? _commentController.text
          : null,
      vibeTagIds: _selectedVibes.isNotEmpty ? _selectedVibes.toList() : null,
      locationLat: position?.latitude,
      locationLon: position?.longitude,
    );

    if (!mounted) return;

    if (checkIn != null) {
      var photosSaved = 0;
      if (_selectedImages.isNotEmpty) {
        final upload = await ref
            .read(uploadRepositoryProvider)
            .uploadPhotos(checkIn.id, _selectedImages);
        if (!mounted) return;
        if (upload.isRight()) {
          photosSaved = _selectedImages.length;
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "You're checked in, but the photos did not upload. "
                'You can add them again below.',
                style: TextStyle(color: Colors.black87),
              ),
              backgroundColor: AppTheme.warning,
            ),
          );
        }
      }
      context.pushReplacement(
        '/celebration',
        extra: CelebrationParams(
          checkinId: checkIn.id,
          bandName: _selectedBandName ?? checkIn.band?.name ?? 'Band',
          venueName: _selectedVenueName ?? checkIn.venue?.name ?? 'Venue',
          earnedBadges: checkIn.earnedBadges ?? const [],
          lineup: [
            NearbyEventLineup(
              bandId: _selectedBandId!,
              isHeadliner: true,
              band: NearbyEventBand(
                id: _selectedBandId!,
                name: _selectedBandName ?? 'Band',
              ),
            ),
          ],
          photoCount: photosSaved,
        ),
      );
      setState(() => _isSubmittingManual = false);
    } else {
      final error = checkInErrorText(
        ref.read(createManualCheckInProvider).error,
      );
      final isDuplicate = isDuplicateCheckIn(error);

      setState(() => _isSubmittingManual = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isDuplicate
                ? "You've already checked in to this band here today"
                : error,
            style: isDuplicate ? const TextStyle(color: Colors.black87) : null,
          ),
          backgroundColor: isDuplicate ? AppTheme.warning : AppTheme.error,
        ),
      );
    }
  }

  void _selectBand(String id, String name) {
    setState(() {
      _selectedBandId = id;
      _selectedBandName = name;
      _isSearchingBand = false;
    });
  }

  /// Add a band that search does not know, then use it for this check-in.
  Future<void> _addBand(String name) async {
    final result = await ref
        .read(bandRepositoryProvider)
        .createBand(CreateBandRequest(name: name));
    if (!mounted) return;
    result.fold(
      (failure) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not add the band. ${failure.message}'),
          backgroundColor: AppTheme.error,
        ),
      ),
      (band) => _selectBand(band.id, band.name),
    );
  }

  void _selectVenue(String id, String name) {
    setState(() {
      _selectedVenueId = id;
      _selectedVenueName = name;
    });
    Navigator.pop(context);
  }

  void _toggleVibe(String vibeId) {
    setState(() {
      if (_selectedVibes.contains(vibeId)) {
        _selectedVibes.remove(vibeId);
      } else {
        _selectedVibes.add(vibeId);
      }
    });
  }

  Future<void> _pickImage() async {
    if (_selectedImages.length >= _maxImages) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Maximum $_maxImages photos allowed'),
          backgroundColor: AppTheme.error,
        ),
      );
      return;
    }

    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1920,
        maxHeight: 1080,
        imageQuality: 85,
      );

      if (image != null) {
        setState(() {
          _selectedImages.add(image);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to pick image. Please try again.'),
          backgroundColor: AppTheme.error,
        ),
      );
    }
  }

  void _removeImage(int index) {
    setState(() {
      _selectedImages.removeAt(index);
    });
  }

  void _showImageOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.textTertiary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 24),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.voltLime.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.photo_library,
                    color: AppTheme.voltLime,
                  ),
                ),
                title: const Text(
                  'Choose from Gallery',
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _pickImage();
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.hotOrange.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.camera_alt,
                    color: AppTheme.hotOrange,
                  ),
                ),
                title: const Text(
                  'Take a Photo',
                  style: TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _pickImageFromCamera();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImageFromCamera() async {
    if (_selectedImages.length >= _maxImages) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Maximum $_maxImages photos allowed'),
          backgroundColor: AppTheme.error,
        ),
      );
      return;
    }

    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1920,
        maxHeight: 1080,
        imageQuality: 85,
      );

      if (image != null) {
        setState(() {
          _selectedImages.add(image);
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to take photo. Please try again.'),
          backgroundColor: AppTheme.error,
        ),
      );
    }
  }

  Widget _buildBandSearch() {
    return Column(
      children: [
        // Back to event flow
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _screenState = _ScreenState.events;
                  _showAllEvents = true;
                });
              },
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('Back to nearby events'),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.textTertiary,
              ),
            ),
          ),
        ),
        // Search Bar
        Container(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "What are you watching?",
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: TextField(
                  controller: _bandSearchController,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Search for a band...',
                    hintStyle: TextStyle(color: AppTheme.textTertiary),
                    prefixIcon: Icon(
                      Icons.search,
                      color: AppTheme.textTertiary,
                    ),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                  onChanged: (value) {
                    ref.read(bandSearchQueryProvider.notifier).setQuery(value);
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _buildBandSearchResults()),
      ],
    );
  }

  Widget _buildBandSearchResults() {
    final searchQuery = ref.watch(bandSearchQueryProvider);
    final searchResults = ref.watch(searchBandsForCheckinProvider);

    if (searchQuery.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.search,
                size: 64,
                color: AppTheme.textTertiary.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 16),
              const Text(
                'Search for a band to check in',
                style: TextStyle(color: AppTheme.textTertiary, fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return searchResults.when(
      data: (bands) {
        if (bands.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.music_off,
                    size: 64,
                    color: AppTheme.textTertiary.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No bands found for "$searchQuery"',
                    style: const TextStyle(
                      color: AppTheme.textTertiary,
                      fontSize: 16,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (searchQuery.trim().length > 1)
                    OutlinedButton.icon(
                      onPressed: () => _addBand(searchQuery.trim()),
                      icon: const Icon(Icons.add),
                      label: Text('Add "${searchQuery.trim()}"'),
                    ),
                ],
              ),
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: bands.length,
          itemBuilder: (context, index) {
            final band = bands[index];
            return _BandSearchResult(
              name: band.name,
              genre: band.genre ?? 'Unknown Genre',
              imageUrl: band.imageUrl,
              onTap: () => _selectBand(band.id, band.name),
            );
          },
        );
      },
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(color: AppTheme.voltLime),
        ),
      ),
      error: (error, stack) {
        if (error.toString().contains('Query changed')) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(color: AppTheme.voltLime),
            ),
          );
        }

        return RefreshIndicator(
          color: AppTheme.voltLime,
          onRefresh: () async {
            ref.invalidate(searchBandsForCheckinProvider);
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              const SizedBox(height: 80),
              Icon(
                Icons.error_outline,
                size: 64,
                color: AppTheme.error.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 16),
              const Text(
                'Failed to search bands',
                style: TextStyle(color: AppTheme.textTertiary, fontSize: 16),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => ref.invalidate(searchBandsForCheckinProvider),
                child: const Text(
                  'Retry',
                  style: TextStyle(color: AppTheme.voltLime),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCheckInForm() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Back to event flow
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _screenState = _ScreenState.events;
                  _showAllEvents = true;
                });
              },
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('Back to nearby events'),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.textTertiary,
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Selected Band Header
          _SelectedBandCard(
            bandName: _selectedBandName ?? '',
            onClear: () => setState(() {
              _selectedBandId = null;
              _selectedBandName = null;
              _isSearchingBand = true;
            }),
          ),
          const SizedBox(height: 24),

          // Venue Selector
          const _SectionTitle(title: 'Where are you?'),
          const SizedBox(height: 12),
          _VenueSelector(
            selectedVenueName: _selectedVenueName,
            onTap: _showVenueSearch,
          ),
          const SizedBox(height: 24),

          // Rating
          const _SectionTitle(title: 'How is it?'),
          const SizedBox(height: 12),
          _RatingSelector(
            rating: _rating,
            onChanged: (value) => setState(() => _rating = value),
          ),
          const SizedBox(height: 24),

          // Photo
          _SectionTitle(
            title: 'Add photos (${_selectedImages.length}/$_maxImages)',
          ),
          const SizedBox(height: 12),
          _PhotoSelector(
            selectedImages: _selectedImages,
            maxImages: _maxImages,
            onAddPhoto: _showImageOptions,
            onRemovePhoto: _removeImage,
          ),
          const SizedBox(height: 24),

          // Vibes (optional, so the section is left out if tags cannot load)
          if (ref.watch(vibeTagsProvider).value case final vibes?
              when vibes.isNotEmpty) ...[
            const _SectionTitle(title: 'Tag the vibes'),
            const SizedBox(height: 12),
            _VibeSelector(
              vibes: vibes,
              selectedVibes: _selectedVibes,
              onToggle: _toggleVibe,
            ),
            const SizedBox(height: 24),
          ],

          // Comment
          const _SectionTitle(title: "What's the vibe? (optional)"),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              controller: _commentController,
              style: const TextStyle(color: AppTheme.textPrimary),
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Share your experience...',
                hintStyle: TextStyle(color: AppTheme.textTertiary),
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(16),
              ),
            ),
          ),
          const SizedBox(height: 32),

          // Submit Button — manual check-in (band + venue fallback)
          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton(
              onPressed: _canSubmitManual ? _submitManualCheckIn : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.voltLime,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.check_circle,
                    color: Theme.of(context).scaffoldBackgroundColor,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Check In',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).scaffoldBackgroundColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  void _showVenueSearch() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => _VenueSearchSheet(
          scrollController: scrollController,
          onSelect: _selectVenue,
          position: _cachedPosition,
        ),
      ),
    );
  }
}

// ======== EVENT CARD WIDGET ========

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.event,
    required this.isCheckingIn,
    required this.onCheckIn,
  });

  final NearbyEvent event;
  final bool isCheckingIn;
  final VoidCallback onCheckIn;

  @override
  Widget build(BuildContext context) {
    final eventName =
        event.eventName ??
        event.band?.name ??
        event.lineup?.firstOrNull?.band?.name ??
        'Live Music';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Event name + distance
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      eventName,
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (event.venue?.name != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(
                            Icons.location_on,
                            color: AppTheme.textTertiary,
                            size: 14,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              [
                                event.venue!.name,
                                if (event.venue?.city != null)
                                  event.venue!.city,
                              ].join(', '),
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 14,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              // Distance badge
              if (event.distanceKm != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.voltLime.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    formatDistance(event.distanceKm!),
                    style: const TextStyle(
                      color: AppTheme.voltLime,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),

          // Time info
          if (event.doorsTime != null || event.startTime != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(
                  Icons.schedule,
                  color: AppTheme.textTertiary,
                  size: 14,
                ),
                const SizedBox(width: 4),
                Text(
                  [
                    if (event.doorsTime != null)
                      'Doors: ${formatClockTime(event.doorsTime!)}',
                    if (event.startTime != null)
                      'Starts: ${formatClockTime(event.startTime!)}',
                  ].join(' | '),
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ],

          // Lineup chips (first 3)
          if (event.lineup != null && event.lineup!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: event.lineup!.take(3).map((entry) {
                final name = entry.band?.name ?? 'TBA';
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                    border: entry.isHeadliner
                        ? Border.all(
                            color: AppTheme.voltLime.withValues(alpha: 0.5),
                          )
                        : null,
                  ),
                  child: Text(
                    name,
                    style: TextStyle(
                      color: entry.isHeadliner
                          ? AppTheme.voltLime
                          : AppTheme.textSecondary,
                      fontSize: 12,
                      fontWeight: entry.isHeadliner
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],

          // Check-in count
          if (event.checkinCount != null && event.checkinCount! > 0) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(
                  Icons.people,
                  color: AppTheme.textTertiary,
                  size: 14,
                ),
                const SizedBox(width: 4),
                Text(
                  '${event.checkinCount} checked in',
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),

          // CHECK IN button
          Semantics(
            label: checkInSemantics(
              eventName: eventName,
              venueName: event.venue?.name,
            ),
            button: true,
            enabled: !isCheckingIn,
            child: isCheckingIn
                ? const NeonGlassPanel(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: AppTheme.neonCyan,
                          strokeWidth: 2,
                        ),
                      ),
                    ),
                  )
                : NeonGradientButton(
                    onPressed: onCheckIn,
                    label: 'Check In',
                    icon: Icons.check_circle_outline,
                  ),
          ),
        ],
      ),
    );
  }
}

// ======== LEGACY WIDGETS (preserved for manual check-in fallback) ========

class _BandSearchResult extends StatelessWidget {
  const _BandSearchResult({
    required this.name,
    required this.genre,
    required this.onTap,
    this.imageUrl,
  });

  final String name;
  final String genre;
  final VoidCallback onTap;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      leading: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          gradient: imageUrl == null ? AppTheme.primaryGradient : null,
          borderRadius: BorderRadius.circular(12),
          image: imageUrl != null
              ? DecorationImage(
                  image: CachedNetworkImageProvider(imageUrl!),
                  fit: BoxFit.cover,
                )
              : null,
        ),
        child: imageUrl == null
            ? Icon(
                Icons.music_note,
                color: Theme.of(context).scaffoldBackgroundColor,
                size: 28,
              )
            : null,
      ),
      title: Text(
        name,
        style: const TextStyle(
          color: AppTheme.textPrimary,
          fontWeight: FontWeight.bold,
          fontSize: 16,
        ),
      ),
      subtitle: Text(
        genre,
        style: const TextStyle(color: AppTheme.textTertiary),
      ),
      trailing: const Icon(Icons.add_circle, color: AppTheme.voltLime),
    );
  }
}

class _SelectedBandCard extends StatelessWidget {
  const _SelectedBandCard({required this.bandName, required this.onClear});

  final String bandName;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: AppTheme.primaryGradient,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.music_note,
              color: Theme.of(context).scaffoldBackgroundColor,
              size: 32,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Checking in to',
                  style: TextStyle(
                    color: Theme.of(
                      context,
                    ).scaffoldBackgroundColor.withValues(alpha: 0.7),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  bandName,
                  style: TextStyle(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onClear,
            icon: Icon(
              Icons.close,
              color: Theme.of(
                context,
              ).scaffoldBackgroundColor.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        color: AppTheme.textPrimary,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _VenueSelector extends StatelessWidget {
  const _VenueSelector({required this.selectedVenueName, required this.onTap});

  final String? selectedVenueName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: selectedVenueName != null
              ? Border.all(color: AppTheme.voltLime)
              : null,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.voltLime.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.location_on, color: AppTheme.voltLime),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                selectedVenueName ?? 'Select venue...',
                style: TextStyle(
                  color: selectedVenueName != null
                      ? AppTheme.textPrimary
                      : AppTheme.textTertiary,
                  fontSize: 16,
                  fontWeight: selectedVenueName != null
                      ? FontWeight.w600
                      : FontWeight.normal,
                ),
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.textTertiary),
          ],
        ),
      ),
    );
  }
}

class _RatingSelector extends StatelessWidget {
  const _RatingSelector({required this.rating, required this.onChanged});

  final double rating;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(5, (index) {
        final starValue = index + 1.0;
        final isActive = starValue <= rating;
        final isHalf = rating > index && rating < starValue;

        return GestureDetector(
          onTap: () => onChanged(starValue),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(
              isActive
                  ? Icons.star
                  : (isHalf ? Icons.star_half : Icons.star_border),
              size: 48,
              color: isActive || isHalf
                  ? AppTheme.voltLime
                  : AppTheme.ratingInactive,
            ),
          ),
        );
      }),
    );
  }
}

class _PhotoSelector extends StatelessWidget {
  const _PhotoSelector({
    required this.selectedImages,
    required this.maxImages,
    required this.onAddPhoto,
    required this.onRemovePhoto,
  });

  final List<XFile> selectedImages;
  final int maxImages;
  final VoidCallback onAddPhoto;
  final void Function(int) onRemovePhoto;

  @override
  Widget build(BuildContext context) {
    if (selectedImages.isEmpty) {
      return GestureDetector(
        onTap: onAddPhoto,
        child: Container(
          height: 120,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: AppTheme.textTertiary.withValues(alpha: 0.3),
              width: 2,
              style: BorderStyle.solid,
            ),
          ),
          child: const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.camera_alt, color: AppTheme.textTertiary, size: 32),
                SizedBox(height: 8),
                Text(
                  'Tap to add photo',
                  style: TextStyle(color: AppTheme.textTertiary, fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 120,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount:
            selectedImages.length + (selectedImages.length < maxImages ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == selectedImages.length) {
            return GestureDetector(
              onTap: onAddPhoto,
              child: Container(
                width: 100,
                height: 120,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.textTertiary.withValues(alpha: 0.3),
                    width: 2,
                    style: BorderStyle.solid,
                  ),
                ),
                child: const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add, color: AppTheme.textTertiary, size: 28),
                      SizedBox(height: 4),
                      Text(
                        'Add',
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return Container(
            width: 100,
            height: 120,
            margin: const EdgeInsets.only(right: 12),
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(selectedImages[index].path),
                    width: 100,
                    height: 120,
                    fit: BoxFit.cover,
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: GestureDetector(
                    onTap: () => onRemovePhoto(index),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: AppTheme.error.withValues(alpha: 0.9),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _VibeSelector extends StatefulWidget {
  const _VibeSelector({
    required this.vibes,
    required this.selectedVibes,
    required this.onToggle,
  });

  final List<VibeTag> vibes;
  final Set<String> selectedVibes;
  final Function(String) onToggle;

  @override
  State<_VibeSelector> createState() => _VibeSelectorState();
}

class _VibeSelectorState extends State<_VibeSelector> {
  static const int _initialCount = 6;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    // Auto-expand if any hidden vibe is already selected
    final hasHiddenSelection =
        widget.vibes.length > _initialCount &&
        widget.vibes
            .skip(_initialCount)
            .any((v) => widget.selectedVibes.contains(v.id));
    final showAll = _expanded || hasHiddenSelection;
    final visibleVibes = showAll
        ? widget.vibes
        : widget.vibes.take(_initialCount).toList();

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ...visibleVibes.map((vibe) {
          final isSelected = widget.selectedVibes.contains(vibe.id);
          return GestureDetector(
            onTap: () => widget.onToggle(vibe.id),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppTheme.voltLime
                    : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
                border: isSelected
                    ? null
                    : Border.all(
                        color: AppTheme.textTertiary.withValues(alpha: 0.3),
                      ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (vibe.icon case final icon?) ...[
                    Text(icon, style: const TextStyle(fontSize: 14)),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    vibe.displayName,
                    style: TextStyle(
                      color: isSelected
                          ? Theme.of(context).scaffoldBackgroundColor
                          : AppTheme.textSecondary,
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
        // "More vibes" chip when collapsed and there are hidden vibes
        if (!showAll && widget.vibes.length > _initialCount)
          GestureDetector(
            onTap: () => setState(() => _expanded = true),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppTheme.voltLime.withValues(alpha: 0.5),
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add, color: AppTheme.voltLime, size: 16),
                  SizedBox(width: 4),
                  Text(
                    'More vibes',
                    style: TextStyle(
                      color: AppTheme.voltLime,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _VenueSearchSheet extends ConsumerStatefulWidget {
  const _VenueSearchSheet({
    required this.scrollController,
    required this.onSelect,
    this.position,
  });

  final ScrollController scrollController;
  final void Function(String id, String name) onSelect;

  /// Where the user is, used as the location of a venue they add.
  final Position? position;

  @override
  ConsumerState<_VenueSearchSheet> createState() => _VenueSearchSheetState();
}

class _VenueSearchSheetState extends ConsumerState<_VenueSearchSheet> {
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;
  List<Venue> _venues = [];
  bool _loading = false;

  /// The query the current results answer; null until a search has finished.
  String? _searched;

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final q = _query.text.trim();
      if (q.length < 2) {
        if (mounted) {
          setState(() {
            _venues = [];
            _searched = null;
            _loading = false;
          });
        }
        return;
      }
      if (mounted) {
        setState(() => _loading = true);
      }
      try {
        final repo = ref.read(venueRepositoryProvider);
        final page = await repo.searchVenues(query: q, page: 1, limit: 25);
        if (!mounted) {
          return;
        }
        setState(() {
          _venues = page.venues;
          _searched = q;
          _loading = false;
        });
      } catch (_) {
        if (mounted) {
          setState(() {
            _venues = [];
            _searched = null;
            _loading = false;
          });
        }
      }
    });
  }

  Future<void> _addVenue(String name) async {
    final city = await showDialog<String>(
      context: context,
      builder: (context) => _VenueCityDialog(venueName: name),
    );
    if (city == null || !mounted) return;
    setState(() => _loading = true);
    try {
      final venue = await ref
          .read(venueRepositoryProvider)
          .createVenue(
            CreateVenueRequest(
              name: name,
              city: city,
              latitude: widget.position?.latitude,
              longitude: widget.position?.longitude,
            ),
          );
      if (mounted) widget.onSelect(venue.id, venue.name);
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not add the venue. Please try again.'),
          backgroundColor: AppTheme.error,
        ),
      );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.only(top: 12),
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: AppTheme.textTertiary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: TextField(
              controller: _query,
              style: const TextStyle(color: AppTheme.textPrimary),
              decoration: const InputDecoration(
                hintText: 'Search venues (type at least 2 characters)...',
                hintStyle: TextStyle(color: AppTheme.textTertiary),
                prefixIcon: Icon(Icons.search, color: AppTheme.textTertiary),
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
            ),
          ),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(8),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        Expanded(
          child: ListView.builder(
            controller: widget.scrollController,
            itemCount: _venues.length + (_searched != null ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == _venues.length) {
                return ListTile(
                  leading: const Icon(Icons.add, color: AppTheme.voltLime),
                  title: Text('Add "$_searched"'),
                  subtitle: const Text("Can't see your venue? Add it."),
                  onTap: _loading ? null : () => _addVenue(_searched!),
                );
              }
              final v = _venues[index];
              final loc = <String>[
                if (v.city != null && v.city!.isNotEmpty) v.city!,
                if (v.state != null && v.state!.isNotEmpty) v.state!,
              ].join(', ');
              return ListTile(
                onTap: () => widget.onSelect(v.id, v.name),
                leading: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppTheme.hotOrange.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.location_on,
                    color: AppTheme.hotOrange,
                  ),
                ),
                title: Text(
                  v.name,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  loc.isEmpty ? 'Venue' : loc,
                  style: const TextStyle(color: AppTheme.textTertiary),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  color: AppTheme.textTertiary,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Asks which city a new venue is in, so it can be told apart from others.
class _VenueCityDialog extends StatefulWidget {
  const _VenueCityDialog({required this.venueName});

  final String venueName;

  @override
  State<_VenueCityDialog> createState() => _VenueCityDialogState();
}

class _VenueCityDialogState extends State<_VenueCityDialog> {
  final TextEditingController _city = TextEditingController();

  @override
  void dispose() {
    _city.dispose();
    super.dispose();
  }

  void _submit() {
    final city = _city.text.trim();
    if (city.isNotEmpty) Navigator.of(context).pop(city);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Add ${widget.venueName}'),
      content: TextField(
        controller: _city,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'City'),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Add venue')),
      ],
    );
  }
}
