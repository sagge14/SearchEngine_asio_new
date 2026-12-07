//
// Created by Sg on 29.09.2024.
//

#include "TelegaWay.h"
#include "SQLite/mySQLite.h"
#include <algorithm>
#include <chrono>
#include <ctime>
#include <filesystem>
#include <thread>

// Вспомогательная функция, чтобы получить текущий год в виде строки
static std::string getCurrentYear() {
    using clock = std::chrono::system_clock;
    std::time_t t = std::chrono::system_clock::to_time_t(clock::now());
    std::tm* tmPtr = std::localtime(&t);
    int year = 1900 + tmPtr->tm_year;
    return std::to_string(year);
}


// Функция для получения текущей даты в формате dd-mm-yyyy
std::string getCurrentDate() {
    std::time_t now = std::time(nullptr);
    std::tm* localTm = std::localtime(&now);
    char buffer[11]; // "dd-mm-yyyy" + '\0'
    std::strftime(buffer, sizeof(buffer), "%d.%m.%Y", localTm);
    return std::string(buffer);
}

// Функция для получения текущего времени в формате HH:MM:SS
std::string getCurrentTime() {
    std::time_t now = std::time(nullptr);
    std::tm* localTm = std::localtime(&now);
    char buffer[9]; // "HH:MM:SS" + '\0'
    std::strftime(buffer, sizeof(buffer), "%H:%M:%S", localTm);
    return std::string(buffer);
}

static std::string escapeSqlLiteral(const std::string& value) {
    std::string escaped;
    escaped.reserve(value.size());

    for (const char ch : value) {
        escaped.push_back(ch);
        if (ch == '\'')
            escaped.push_back('\'');
    }

    return escaped;
}

static mySQLite::RowList readWayRows(const std::string& path, const std::string& sql)
{
    using namespace std::chrono_literals;
    using Clock = std::chrono::steady_clock;
    const auto deadline = Clock::now() + 750ms;
    mySQLite database(path, mySQLite::OpenMode::ReadOnly, 0);
    for (;;) {
        try {
            return database.queryRows(sql);
        }
        catch (const SQLiteQueryError& error) {
            const int primaryCode = error.sqliteRc() & 0xff;
            const auto now = Clock::now();
            if ((primaryCode != SQLITE_BUSY && primaryCode != SQLITE_LOCKED) || now >= deadline)
                throw;
            std::this_thread::sleep_until(std::min(deadline, now + 40ms));
        }
    }
}

[[maybe_unused]] TelegaWay::TelegaWay(const std::string& num, Telega::TYPE _type) {


    std::string type_str = _type == Telega::TYPE::VHOD ? "1" : "2";
    const std::string sql_num = "'" + escapeSqlLiteral(num) + "'";
    auto condition = "where type = " + type_str + " and number = " + sql_num;

    result_way = readWayRows(base_way_dir, "select * from way " + condition);

    // base.db contains only the live F12 queue.  Historical/future server
    // years must return the yearly way journal without consulting it.
    if (work_year != getCurrentYear())
        return;

    // The live queue is an optional enrichment source.  Do not let a missing
    // base.db make the yearly way history unavailable, and never create it.
    std::error_code existsError;
    const auto basePath = std::filesystem::u8path(base_f12_dir);
    if (!std::filesystem::exists(basePath, existsError) && !existsError)
        return;


    condition =
        "where type = " + type_str +
        " and print = '0'"
        " and (trim(number) = " + sql_num +
        " or trim(number) = trim(coalesce(Sr, '') || ' ' || " + sql_num + "))"
        " order by ind desc limit 1";

    const auto queueRows = readWayRows(base_f12_dir, "select * from tab " + condition);
    if (queueRows.empty())
        return;

    std::map<std::string, std::string> empty_map;

    empty_map["number"] = num;
    empty_map["ddate"]   = getCurrentDate();
    empty_map["ttime"]   = getCurrentTime();
    empty_map["kuda"]   = "L-k:" + queueRows.front().at("GdeSht");
    empty_map["type"]   = type_str;
    empty_map["ind"]    = "0";
    empty_map["str"]    = "-";
    empty_map["pos"]    = "-";

    result_way.push_back(empty_map);

}
