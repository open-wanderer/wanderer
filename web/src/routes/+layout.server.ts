// +layout.ts
import '#lib/i18n/index.ts';
import type { LayoutServerLoad } from './$types';
import { ORIGIN } from "$app/env/private";
import type { InstanceSettings } from '#lib/models/instance_settings.ts';
import type { Settings } from '#lib/models/settings.ts';
import { ANNOUNCEMENT_COOKIE } from '#lib/util/instance_util.ts';
import { notifications_index } from '#lib/stores/notification_store.ts';
import type { AuthRecord } from 'pocketbase';

// The page works without these settings, so a failure only hides them.
async function instance_settings_show(locals: App.Locals): Promise<InstanceSettings> {
	try {
		// The about text can be long and only the landing page needs it.
		const { about, ...instance } = await locals.pb.collection('instance_settings').getOne<InstanceSettings>('instancesetting', {
			requestKey: null,
			signal: AbortSignal.timeout(3000)
		})
		return instance
	} catch (e) {
		console.warn('Failed to load the instance settings', e)
		return {}
	}
}

export const load: LayoutServerLoad = async ({ locals, fetch, cookies }) => {
	const instancePromise = instance_settings_show(locals)

	let notifications
	if (locals.user?.id) {
		notifications = await notifications_index({ recipient: locals.user.actor }, 1, 10, fetch);
	}
	return { settings: locals.settings as Settings, user: locals.user as AuthRecord, notifications, origin: ORIGIN, instance: await instancePromise, dismissedAnnouncement: cookies.get(ANNOUNCEMENT_COOKIE) }
}