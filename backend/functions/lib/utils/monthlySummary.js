"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.updateMonthlySummary = updateMonthlySummary;
const firestore_1 = require("firebase-admin/firestore");
/**
 * Recalculates the monthly summary for a given user and month.
 * Mirrors the logic in src/services/expenses.ts:223-286.
 */
async function updateMonthlySummary(userId, month) {
    const db = (0, firestore_1.getFirestore)();
    const expensesRef = db.collection(`users/${userId}/expenses`);
    const snapshot = await expensesRef.where('month', '==', month).get();
    let totalSpent = 0;
    let totalSpentHome = 0;
    let totalIncome = 0;
    let spendingCount = 0;
    const categoryTotals = {};
    for (const doc of snapshot.docs) {
        const data = doc.data();
        const amount = typeof data.amount === 'number' ? data.amount : 0;
        const amountHome = typeof data.amountHome === 'number' ? data.amountHome : 0;
        if (data.type === 'income') {
            totalIncome += amount;
            continue;
        }
        totalSpent += amount;
        totalSpentHome += amountHome;
        spendingCount += 1;
        const cat = data.category || 'other';
        categoryTotals[cat] = (categoryTotals[cat] || 0) + amount;
    }
    const summary = {
        totalSpent,
        totalSpentHome,
        totalIncome,
        categoryTotals,
        transactionCount: spendingCount,
        updatedAt: firestore_1.FieldValue.serverTimestamp(),
    };
    const summaryRef = db.doc(`users/${userId}/monthlySummaries/${month}`);
    await summaryRef.set(summary, { merge: true });
}
//# sourceMappingURL=monthlySummary.js.map