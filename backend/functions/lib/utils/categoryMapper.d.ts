/**
 * Maps Plaid personal_finance_category.primary values to SpendWise category IDs.
 *
 * SpendWise categories: food, transport, rent, entertainment, education, shopping, health, other
 * Plaid categories: https://plaid.com/documents/transactions-personal-finance-category-taxonomy.csv
 */
export declare function mapPlaidCategory(category?: {
    primary?: string;
    detailed?: string;
} | null): string;
//# sourceMappingURL=categoryMapper.d.ts.map