import { QueryDocumentSnapshot } from 'firebase-admin/firestore';
export interface PushNotificationPayload {
    title: string;
    body: string;
    type: string;
    destination?: string;
    deepLink?: string;
    data?: Record<string, string | number | boolean | null | undefined>;
}
interface PushDeviceDocument {
    fcmToken?: string;
    pushEnabled?: boolean;
    nudgesEnabled?: boolean;
    authorizationStatus?: string;
    platform?: string;
    timeZone?: string;
    lastNoExpenseNudgeDateKey?: string;
}
export interface PushSendResult {
    successCount: number;
    failureCount: number;
    tokenCount: number;
    failureCodes: string[];
    skippedReason?: 'muted-group';
}
export declare function runNotificationFanOut(label: string, tasks: Array<() => Promise<unknown>>): Promise<void>;
export declare function sendNotificationToUser(userId: string, payload: PushNotificationPayload): Promise<PushSendResult>;
export declare function sendNotificationToDeviceDocs(docs: QueryDocumentSnapshot[], payload: PushNotificationPayload): Promise<PushSendResult>;
export declare function buildQueuedNotificationData(userId: string, payload: PushNotificationPayload, sendAt: Date): Record<string, unknown>;
export declare function canReceivePush(device: PushDeviceDocument): boolean;
export {};
//# sourceMappingURL=pushNotifications.d.ts.map