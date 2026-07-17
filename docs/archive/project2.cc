/*
 * Copyright (C) Mohsen Zohrevandi, 2017
 *               Rida Bazzi 2019
 * Do not share this file with anyone
 */
#include <iostream>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>
#include "lexer.h"

using namespace std;

struct Rule {
    string lhs;
    vector<string> rhs;
};

LexicalAnalyzer lexer;
vector<Rule> grammarRules;
unordered_set<string> nonTerminals;
vector<string> terminalOrder;
vector<string> nonTerminalOrder;
string startSymbol;

void SyntaxError()
{
    cout << "SYNTAX ERROR !!!!!!!!!!!!!!" << endl;
    exit(1);
}

Token Expect(TokenType expected)
{
    Token token = lexer.GetToken();
    if (token.token_type != expected) {
        SyntaxError();
    }
    return token;
}

bool IsNonTerminal(const string& symbol, const unordered_set<string>& nts)
{
    return nts.find(symbol) != nts.end();
}

void AppendIfAbsent(vector<string>& order, unordered_set<string>& seen, const string& symbol)
{
    if (seen.count(symbol) == 0) {
        seen.insert(symbol);
        order.push_back(symbol);
    }
}

bool AddSet(set<string>& destination, const set<string>& source)
{
    bool changed = false;
    // I use this helper a lot when I keep growing FIRST/FOLLOW sets.
    for (const string& item : source) {
        if (destination.insert(item).second) {
            changed = true;
        }
    }
    return changed;
}

bool LexicographicLess(const vector<string>& first, const vector<string>& second)
{
    size_t limit = min(first.size(), second.size());
    for (size_t i = 0; i < limit; ++i) {
        if (first[i] != second[i]) {
            return first[i] < second[i];
        }
    }
    return first.size() < second.size();
}

bool RuleLess(const Rule& first, const Rule& second)
{
    if (first.lhs != second.lhs) {
        return first.lhs < second.lhs;
    }
    return LexicographicLess(first.rhs, second.rhs);
}

int CommonPrefixLength(const vector<string>& first, const vector<string>& second)
{
    int length = 0;
    int limit = static_cast<int>(min(first.size(), second.size()));
    while (length < limit && first[length] == second[length]) {
        ++length;
    }
    return length;
}

vector<string> ExtractPrefix(const vector<string>& symbols, int prefixLength)
{
    return vector<string>(symbols.begin(), symbols.begin() + prefixLength);
}

vector<string> ExtractSuffix(const vector<string>& symbols, int prefixLength)
{
    return vector<string>(symbols.begin() + prefixLength, symbols.end());
}

bool StartsWith(const vector<string>& symbols, const vector<string>& prefix)
{
    if (prefix.size() > symbols.size()) {
        return false;
    }
    for (size_t i = 0; i < prefix.size(); ++i) {
        if (symbols[i] != prefix[i]) {
            return false;
        }
    }
    return true;
}

vector<string> OrderedItems(const set<string>& values, const vector<string>& order, bool dollarFirst = false)
{
    vector<string> items;
    if (dollarFirst && values.find("$") != values.end()) {
        items.push_back("$");
    }
    for (const string& symbol : order) {
        if (values.find(symbol) != values.end()) {
            items.push_back(symbol);
        }
    }
    return items;
}

void PrintNamedSet(const string& label, const vector<string>& items)
{
    cout << label << " = {";
    if (items.empty()) {
        cout << " ";
    } else {
        cout << " ";
        for (size_t i = 0; i < items.size(); ++i) {
            if (i > 0) {
                cout << ", ";
            }
            cout << items[i];
        }
        cout << " ";
    }
    cout << "}" << endl;
}

void PrintRule(const Rule& rule)
{
    cout << rule.lhs << " ->";
    if (!rule.rhs.empty()) {
        cout << " ";
        for (size_t i = 0; i < rule.rhs.size(); ++i) {
            if (i > 0) {
                cout << " ";
            }
            cout << rule.rhs[i];
        }
    }
    cout << " #" << endl;
}

set<string> ComputeNullable(const vector<Rule>& rules, const unordered_set<string>& nts)
{
    set<string> nullable;
    bool changed = true;

    // Keep going until one full pass adds nothing new.
    while (changed) {
        changed = false;
        for (const Rule& rule : rules) {
            bool allNullable = true;
            for (const string& symbol : rule.rhs) {
                if (!IsNonTerminal(symbol, nts) || nullable.find(symbol) == nullable.end()) {
                    allNullable = false;
                    break;
                }
            }
            if (allNullable && nullable.insert(rule.lhs).second) {
                // cout << "nullable added: " << rule.lhs << endl;
                changed = true;
            }
        }
    }

    return nullable;
}

unordered_map<string, set<string>> ComputeFirstSets(
    const vector<Rule>& rules,
    const unordered_set<string>& nts,
    const set<string>& nullable)
{
    unordered_map<string, set<string>> first;

    for (const string& nonTerminal : nts) {
        first[nonTerminal] = {};
    }
    for (const Rule& rule : rules) {
        for (const string& symbol : rule.rhs) {
            if (!IsNonTerminal(symbol, nts)) {
                // FIRST(terminal) is just the terminal itself.
                first[symbol].insert(symbol);
            }
        }
    }

    // Standard fixed-point loop for FIRST.
    bool changed = true;
    while (changed) {
        changed = false;
        for (const Rule& rule : rules) {
            for (const string& symbol : rule.rhs) {
                changed = AddSet(first[rule.lhs], first[symbol]) || changed;
                if (!IsNonTerminal(symbol, nts) || nullable.find(symbol) == nullable.end()) {
                    break;
                }
            }
        }
    }

    return first;
}

set<string> FirstOfSuffix(
    const vector<string>& rhs,
    size_t startIndex,
    const unordered_map<string, set<string>>& first,
    const unordered_set<string>& nts,
    const set<string>& nullable)
{
    set<string> result;
    for (size_t i = startIndex; i < rhs.size(); ++i) {
        const string& symbol = rhs[i];
        if (IsNonTerminal(symbol, nts)) {
            AddSet(result, first.at(symbol));
            if (nullable.find(symbol) == nullable.end()) {
                return result;
            }
        } else {
            result.insert(symbol);
            return result;
        }
    }
    return result;
}

bool SuffixIsNullable(
    const vector<string>& rhs,
    size_t startIndex,
    const unordered_set<string>& nts,
    const set<string>& nullable)
{
    for (size_t i = startIndex; i < rhs.size(); ++i) {
        if (!IsNonTerminal(rhs[i], nts) || nullable.find(rhs[i]) == nullable.end()) {
            return false;
        }
    }
    return true;
}

unordered_map<string, set<string>> ComputeFollowSets(
    const vector<Rule>& rules,
    const unordered_set<string>& nts,
    const set<string>& nullable,
    const unordered_map<string, set<string>>& first)
{
    unordered_map<string, set<string>> follow;
    for (const string& nonTerminal : nts) {
        follow[nonTerminal] = {};
    }
    // FOLLOW(start) always contains EOF.
    follow[startSymbol].insert("$");

    bool changed = true;
    while (changed) {
        changed = false;
        for (const Rule& rule : rules) {
            for (size_t i = 0; i < rule.rhs.size(); ++i) {
                const string& symbol = rule.rhs[i];
                if (!IsNonTerminal(symbol, nts)) {
                    continue;
                }

                set<string> suffixFirst = FirstOfSuffix(rule.rhs, i + 1, first, nts, nullable);
                changed = AddSet(follow[symbol], suffixFirst) || changed;

                // If the suffix can vanish, FOLLOW(lhs) also belongs here.
                if (SuffixIsNullable(rule.rhs, i + 1, nts, nullable)) {
                    changed = AddSet(follow[symbol], follow[rule.lhs]) || changed;
                }
            }
        }
    }

    return follow;
}

bool LeftFactorOneGroup(vector<Rule>& rules, const string& lhs, unordered_map<string, int>& counters)
{
    vector<int> indices;
    for (size_t i = 0; i < rules.size(); ++i) {
        if (rules[i].lhs == lhs) {
            indices.push_back(static_cast<int>(i));
        }
    }

    int bestLength = 0;
    vector<string> bestPrefix;
    bool found = false;

    for (size_t i = 0; i < indices.size(); ++i) {
        for (size_t j = i + 1; j < indices.size(); ++j) {
            int prefixLength = CommonPrefixLength(rules[indices[i]].rhs, rules[indices[j]].rhs);
            if (prefixLength <= 0) {
                continue;
            }

            vector<string> prefix = ExtractPrefix(rules[indices[i]].rhs, prefixLength);
            if (!found || prefixLength > bestLength ||
                (prefixLength == bestLength && LexicographicLess(prefix, bestPrefix))) {
                found = true;
                bestLength = prefixLength;
                bestPrefix = prefix;
            }
        }
    }

    if (!found) {
        return false;
    }

    // Replace all matching rules with one shared prefix rule and helper rules.
    vector<int> selectedIndices;
    for (int index : indices) {
        if (StartsWith(rules[index].rhs, bestPrefix)) {
            selectedIndices.push_back(index);
        }
    }

    string newName = lhs + to_string(++counters[lhs]);
    // cout << "left factoring " << lhs << " into helper " << newName << endl;

    vector<Rule> updatedRules;
    unordered_set<int> selectedSet(selectedIndices.begin(), selectedIndices.end());
    for (size_t i = 0; i < rules.size(); ++i) {
        if (selectedSet.find(static_cast<int>(i)) == selectedSet.end()) {
            updatedRules.push_back(rules[i]);
        }
    }

    Rule factoredRule;
    factoredRule.lhs = lhs;
    factoredRule.rhs = bestPrefix;
    factoredRule.rhs.push_back(newName);
    updatedRules.push_back(factoredRule);

    for (int index : selectedIndices) {
        Rule newRule;
        newRule.lhs = newName;
        newRule.rhs = ExtractSuffix(rules[index].rhs, bestLength);
        updatedRules.push_back(newRule);
    }

    rules.swap(updatedRules);
    return true;
}

vector<Rule> LeftFactorGrammar(const vector<Rule>& inputRules)
{
    vector<Rule> rules = inputRules;
    unordered_map<string, int> counters;
    bool changed = true;

    // Repeat until there is nothing left to factor.
    while (changed) {
        changed = false;

        unordered_set<string> seenLhs;
        vector<string> lhsOrder;
        for (const Rule& rule : rules) {
            if (seenLhs.insert(rule.lhs).second) {
                lhsOrder.push_back(rule.lhs);
            }
        }

        for (const string& lhs : lhsOrder) {
            while (LeftFactorOneGroup(rules, lhs, counters)) {
                changed = true;
            }
        }
    }

    sort(rules.begin(), rules.end(), RuleLess);
    return rules;
}

vector<Rule> EliminateLeftRecursion(const vector<Rule>& inputRules)
{
    set<string> sortedNonTerminals;
    for (const Rule& rule : inputRules) {
        sortedNonTerminals.insert(rule.lhs);
    }

    vector<string> originalNonTerminals(sortedNonTerminals.begin(), sortedNonTerminals.end());
    vector<string> allNonTerminals = originalNonTerminals;
    unordered_map<string, vector<Rule>> rulesByLhs;
    unordered_map<string, int> counters;

    for (const string& nonTerminal : originalNonTerminals) {
        rulesByLhs[nonTerminal] = {};
    }
    for (const Rule& rule : inputRules) {
        rulesByLhs[rule.lhs].push_back(rule);
    }

    for (size_t i = 0; i < originalNonTerminals.size(); ++i) {
        const string& current = originalNonTerminals[i];

        // First remove indirect left recursion using earlier non-terminals.
        for (size_t j = 0; j < i; ++j) {
            const string& previous = originalNonTerminals[j];
            vector<Rule> rewrittenRules;

            for (const Rule& rule : rulesByLhs[current]) {
                if (!rule.rhs.empty() && rule.rhs[0] == previous) {
                    vector<string> suffix(rule.rhs.begin() + 1, rule.rhs.end());
                    for (const Rule& replacement : rulesByLhs[previous]) {
                        Rule rewritten;
                        rewritten.lhs = current;
                        rewritten.rhs = replacement.rhs;
                        rewritten.rhs.insert(rewritten.rhs.end(), suffix.begin(), suffix.end());
                        rewrittenRules.push_back(rewritten);
                    }
                } else {
                    rewrittenRules.push_back(rule);
                }
            }

            rulesByLhs[current] = rewrittenRules;
        }

        // Then split into immediate-left-recursive and safe rules.
        vector<Rule> recursiveRules;
        vector<Rule> nonRecursiveRules;
        for (const Rule& rule : rulesByLhs[current]) {
            if (!rule.rhs.empty() && rule.rhs[0] == current) {
                recursiveRules.push_back(rule);
            } else {
                nonRecursiveRules.push_back(rule);
            }
        }

        if (!recursiveRules.empty()) {
            string newName = current + to_string(++counters[current]);
            // cout << "removing left recursion from " << current << " using " << newName << endl;
            vector<Rule> updatedCurrentRules;
            vector<Rule> newRules;

            for (const Rule& rule : nonRecursiveRules) {
                Rule updated;
                updated.lhs = current;
                updated.rhs = rule.rhs;
                updated.rhs.push_back(newName);
                updatedCurrentRules.push_back(updated);
            }

            for (const Rule& rule : recursiveRules) {
                Rule updated;
                updated.lhs = newName;
                updated.rhs.assign(rule.rhs.begin() + 1, rule.rhs.end());
                updated.rhs.push_back(newName);
                newRules.push_back(updated);
            }

            Rule epsilonRule;
            epsilonRule.lhs = newName;
            newRules.push_back(epsilonRule);

            rulesByLhs[current] = updatedCurrentRules;
            rulesByLhs[newName] = newRules;
            allNonTerminals.push_back(newName);
        }
    }

    vector<Rule> result;
    for (const string& nonTerminal : allNonTerminals) {
        for (const Rule& rule : rulesByLhs[nonTerminal]) {
            result.push_back(rule);
        }
    }

    sort(result.begin(), result.end(), RuleLess);
    return result;
}

void BuildSymbolInfo()
{
    nonTerminals.clear();
    terminalOrder.clear();
    nonTerminalOrder.clear();

    for (const Rule& rule : grammarRules) {
        nonTerminals.insert(rule.lhs);
    }

    if (!grammarRules.empty()) {
        startSymbol = grammarRules.front().lhs;
    }

    unordered_set<string> seenTerminals;
    unordered_set<string> seenNonTerminals;

    for (const Rule& rule : grammarRules) {
        AppendIfAbsent(nonTerminalOrder, seenNonTerminals, rule.lhs);
        for (const string& symbol : rule.rhs) {
            if (IsNonTerminal(symbol, nonTerminals)) {
                AppendIfAbsent(nonTerminalOrder, seenNonTerminals, symbol);
            } else {
                AppendIfAbsent(terminalOrder, seenTerminals, symbol);
            }
        }
    }
}

// read grammar
void ReadGrammar() {
    grammarRules.clear();

    if (lexer.peek(1).token_type != ID) {
        SyntaxError();
    }

    while (lexer.peek(1).token_type == ID) {
        string lhs = Expect(ID).lexeme;
        Expect(ARROW);

        // One input rule can turn into multiple stored rules because of OR.
        while (true) {
            Rule rule;
            rule.lhs = lhs;
            while (lexer.peek(1).token_type == ID) {
                rule.rhs.push_back(Expect(ID).lexeme);
            }
            grammarRules.push_back(rule);
            // cout << "read rule for lhs = " << lhs << endl;

            TokenType next = lexer.peek(1).token_type;
            if (next == OR) {
                Expect(OR);
            } else if (next == STAR) {
                Expect(STAR);
                break;
            } else {
                SyntaxError();
            }
        }
    }

    Expect(HASH);
    if (lexer.peek(1).token_type != END_OF_FILE) {
        SyntaxError();
    }

    BuildSymbolInfo();
}

/* 
 * Task 1: 
 * Printing the terminals, then nonterminals of grammar in appearing order
 * output is one line, and all names are space delineated
*/
void Task1()
{
    for (const string& symbol : terminalOrder) {
        cout << symbol << " ";
    }
    for (const string& symbol : nonTerminalOrder) {
        cout << symbol << " ";
    }
}

/*
 * Task 2:
 * Print out nullable set of the grammar in specified format.
*/
void Task2()
{
    set<string> nullable = ComputeNullable(grammarRules, nonTerminals);
    vector<string> items;

    // Nullable has to be printed in first-appearance order.
    for (const string& symbol : nonTerminalOrder) {
        if (nullable.find(symbol) != nullable.end()) {
            items.push_back(symbol);
        }
    }

    cout << "Nullable = {";
    if (items.empty()) {
        cout << " } " << endl;
        return;
    }

    cout << " ";
    for (size_t i = 0; i < items.size(); ++i) {
        if (i > 0) {
            cout << ", ";
        }
        cout << items[i];
    }
    cout << " }";
}

// Task 3: FIRST sets
void Task3()
{
    set<string> nullable = ComputeNullable(grammarRules, nonTerminals);
    unordered_map<string, set<string>> first = ComputeFirstSets(grammarRules, nonTerminals, nullable);

    for (const string& nonTerminal : nonTerminalOrder) {
        vector<string> items = OrderedItems(first[nonTerminal], terminalOrder);
        PrintNamedSet("FIRST(" + nonTerminal + ")", items);
    }
}

// Task 4: FOLLOW sets
void Task4()
{
    set<string> nullable = ComputeNullable(grammarRules, nonTerminals);
    unordered_map<string, set<string>> first = ComputeFirstSets(grammarRules, nonTerminals, nullable);
    unordered_map<string, set<string>> follow =
        ComputeFollowSets(grammarRules, nonTerminals, nullable, first);

    for (const string& nonTerminal : nonTerminalOrder) {
        vector<string> items = OrderedItems(follow[nonTerminal], terminalOrder, true);
        PrintNamedSet("FOLLOW(" + nonTerminal + ")", items);
    }
}

// Task 5: left factoring
void Task5()
{
    vector<Rule> factored = LeftFactorGrammar(grammarRules);
    for (const Rule& rule : factored) {
        PrintRule(rule);
    }
}

// Task 6: eliminate left recursion
void Task6()
{
    vector<Rule> withoutLeftRecursion = EliminateLeftRecursion(grammarRules);
    for (const Rule& rule : withoutLeftRecursion) {
        PrintRule(rule);
    }
}
    
int main (int argc, char* argv[])
{
    int task;

    if (argc < 2)
    {
        cout << "Error: missing argument\n";
        return 1;
    }

    /*
       Note that by convention argv[0] is the name of your executable,
       and the first argument to your program is stored in argv[1]
     */

    task = atoi(argv[1]);
    
    ReadGrammar();  // Reads the input grammar from standard input
                    // and represent it internally in data structures
                    // ad described in project 2 presentation file

    switch (task) {
        case 1: Task1();
            break;

        case 2: Task2();
            break;

        case 3: Task3();
            break;

        case 4: Task4();
            break;

        case 5: Task5();
            break;
        
        case 6: Task6();
            break;

        default:
            cout << "Error: unrecognized task number " << task << "\n";
            break;
    }
    return 0;
}
