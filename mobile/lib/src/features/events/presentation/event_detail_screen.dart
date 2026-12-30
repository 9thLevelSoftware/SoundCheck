import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/providers/providers.dart';
import '../../../shared/utils/open_link.dart';
import '../../../shared/widgets/brand_widgets.dart';
import '../../checkins/domain/nearby_event.dart';
import '../../checkins/presentation/event_check_in.dart';
import 'rsvp_button.dart';
import 'friends_going_widget.dart';
import '../../../shared/utils/distance_formatter.dart';

/// Provider to fetch event detail data.
final eventDetailProvider = FutureProvider.autoDispose
    .family<NearbyEvent, String>((ref, eventId) async {
      final dioClient = ref.watch(dioClientProvider);
      final response = await dioClient.get('/events/$eventId');
      final data = response.data['data'] as Map<String, dynamic>;
      return NearbyEvent.fromJson(data);
    });

/// Event Detail Screen
/// Shows event info with RSVP button and friends-going section.
class EventDetailScreen extends ConsumerWidget {
  final String eventId;

  const EventDetailScreen({required this.eventId, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eventAsync = ref.watch(eventDetailProvider(eventId));

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      // The page brings its own bar once it has loaded.
      appBar: eventAsync.hasValue ? null : AppBar(),
      body: BrandGradientBackground(
        heroAsset: AppTheme.discoverBackdropAsset,
        heroOpacity: 0.24,
        child: eventAsync.when(
          data: (event) => _EventContent(event: event, eventId: eventId),
          loading: () => const Center(
            child: CircularProgressIndicator(color: AppTheme.voltLime),
          ),
          error: (error, _) => _buildErrorState(context, ref),
        ),
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 64, color: AppTheme.error),
            const SizedBox(height: 16),
            const Text(
              'Could not load event details',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () => ref.invalidate(eventDetailProvider(eventId)),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EventContent extends ConsumerStatefulWidget {
  final NearbyEvent event;
  final String eventId;

  const _EventContent({required this.event, required this.eventId});

  @override
  ConsumerState<_EventContent> createState() => _EventContentState();
}

class _EventContentState extends ConsumerState<_EventContent> {
  bool _checkingIn = false;

  NearbyEvent get event => widget.event;
  String get eventId => widget.eventId;

  Future<void> _checkIn() async {
    setState(() => _checkingIn = true);
    await checkInToEvent(context, ref, event);
    if (mounted) setState(() => _checkingIn = false);
  }

  String? get _priceText {
    final low = event.ticketPriceMin;
    final high = event.ticketPriceMax;
    if (low == null && high == null) return null;
    final money = NumberFormat.simpleCurrency();
    if (low == null || high == null || low == high) {
      return money.format(low ?? high);
    }
    return '${money.format(low)} to ${money.format(high)}';
  }

  @override
  Widget build(BuildContext context) {
    final bandImageUrl = event.bands.firstOrNull?.band?.imageUrl;
    final ticketUrl = event.ticketUrl;
    final checkinCount = event.checkinCount ?? 0;
    return CustomScrollView(
      slivers: [
        // Poster header with event art
        SliverAppBar(
          expandedHeight: 330,
          pinned: true,
          backgroundColor: Colors.transparent,
          flexibleSpace: FlexibleSpaceBar(
            background: Stack(
              fit: StackFit.expand,
              children: [
                // Band image or gradient fallback
                if (bandImageUrl != null)
                  CachedNetworkImage(
                    imageUrl: bandImageUrl,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => _buildGradientBg(),
                  )
                else
                  _buildGradientBg(),
                // Gradient overlay for text readability
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppTheme.posterScrimGradient,
                  ),
                ),
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 92,
                  child: EqualizerDivider(height: 34),
                ),
                // Event title and venue info
                Positioned(
                  bottom: 16,
                  left: 16,
                  right: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.title,
                        style: const TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.5,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (event.venue case final venue?) ...[
                        const SizedBox(height: 4),
                        Text(
                          venue.name,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Event details body
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Date and location row
                InkWell(
                  onTap: event.venue == null
                      ? null
                      : () => context.push('/venues/${event.venue!.id}'),
                  child: NeonGlassPanel(child: _buildInfoRow(context)),
                ),

                const SizedBox(height: 24),

                if (event.isCancelled) ...[
                  const NeonGlassPanel(
                    child: Row(
                      children: [
                        Icon(Icons.event_busy, color: AppTheme.error),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'This show has been cancelled',
                            style: TextStyle(
                              color: AppTheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  if (isCheckInDay(event.eventDate)) ...[
                    if (_checkingIn)
                      const Center(
                        child: CircularProgressIndicator(
                          color: AppTheme.voltLime,
                        ),
                      )
                    else
                      SizedBox(
                        width: double.infinity,
                        child: NeonGradientButton(
                          onPressed: _checkIn,
                          label: 'Check In',
                          icon: Icons.check_circle_outline,
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                  if (isPastShow(event.eventDate))
                    const Center(
                      child: Text(
                        'This show has already happened',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  else
                    Center(child: RsvpButton(eventId: eventId)),
                  if (!isPastShow(event.eventDate) &&
                      ticketUrl != null &&
                      ticketUrl.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => openLink(context, ticketUrl),
                        icon: const Icon(Icons.confirmation_number_outlined),
                        label: Text(
                          event.isSoldOut
                              ? 'Sold out: view ticket page'
                              : _priceText == null
                              ? 'Get tickets'
                              : 'Get tickets, $_priceText',
                        ),
                      ),
                    ),
                  ],
                ],

                const SizedBox(height: 16),

                // Friends going section
                Center(child: FriendsGoingWidget(eventId: eventId)),

                const SizedBox(height: 24),

                if (event.bands.isNotEmpty) ...[
                  const _DetailHeading('Lineup'),
                  for (final entry in event.bands)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.music_note,
                        color: AppTheme.voltLime,
                      ),
                      title: Text(entry.band?.name ?? 'To be announced'),
                      subtitle: switch ((
                        entry.isHeadliner,
                        entry.band?.genre,
                      )) {
                        (true, final genre?) => Text('Headliner, $genre'),
                        (true, null) => const Text('Headliner'),
                        (false, final genre?) => Text(genre),
                        _ => null,
                      },
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/bands/${entry.bandId}'),
                    ),
                ],
                if (event.description?.trim() case final about?
                    when about.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const _DetailHeading('About'),
                  Text(
                    about,
                    style: const TextStyle(color: AppTheme.textPrimary),
                  ),
                ],

                const SizedBox(height: 16),

                // Check-in count if available
                if (checkinCount > 0) ...[
                  Row(
                    children: [
                      Expanded(
                        child: StatGlowTile(
                          value: '$checkinCount',
                          label: 'check-in${checkinCount == 1 ? '' : 's'}',
                          icon: Icons.people_outline,
                        ),
                      ),
                    ],
                  ),
                ],

                // Bottom padding for scroll comfort
                const SizedBox(height: 48),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoRow(BuildContext context) {
    String dateDisplay = '';
    try {
      final date = DateTime.parse(event.eventDate);
      dateDisplay = DateFormat('EEE, MMM d, yyyy').format(date);
    } catch (_) {
      dateDisplay = event.eventDate;
    }

    final locationParts = <String>[];
    if (event.venue?.name case final name?) locationParts.add(name);
    if (event.venue?.city case final city?) locationParts.add(city);
    if (event.venue?.state case final state?) locationParts.add(state);
    final times = [
      if (event.doorsTime case final doors?) 'Doors ${formatClockTime(doors)}',
      if (event.startTime case final start?) 'Show ${formatClockTime(start)}',
    ].join(', ');
    final location = locationParts.join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Date
        if (dateDisplay.isNotEmpty)
          Row(
            children: [
              const Icon(
                Icons.calendar_today,
                color: AppTheme.voltLime,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                dateDisplay,
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        if (times.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.schedule,
                color: AppTheme.textSecondary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  times,
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (location.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(
                Icons.location_on_outlined,
                color: AppTheme.textSecondary,
                size: 18,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  location,
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (event.distanceKm != null) ...[
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 26),
            child: Text(
              '${formatDistance(event.distanceKm!)} away',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGradientBg() {
    return Image.asset(
      AppTheme.flashStageMarkPortraitAsset,
      fit: BoxFit.cover,
      semanticLabel: 'SoundCheck event poster artwork',
    );
  }
}

class _DetailHeading extends StatelessWidget {
  const _DetailHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          color: AppTheme.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1,
        ),
      ),
    );
  }
}
