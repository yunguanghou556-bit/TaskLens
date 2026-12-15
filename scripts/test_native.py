"""Build and exercise the native kernels on the Linux CI host."""
import ctypes as ct
import json
from pathlib import Path
import random
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class NativeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        out = tempfile.TemporaryDirectory()
        cls.addClassCleanup(out.cleanup)
        lib = Path(out.name) / "image.so"
        subprocess.run(["g++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                        "-shared", "-fPIC", "-O2", "android/app/src/main/cpp/image.cpp", "android/app/src/main/cpp/habits.cpp",
                        "-o", lib], cwd=ROOT, check=True)
        cls.native = ct.CDLL(str(lib))
        cls.prepare = cls.native.prepare_rgba
        cls.prepare.argtypes = [ct.POINTER(ct.c_uint8), ct.c_uint32, ct.c_uint32, ct.c_uint32]
        cls.sql = Path(out.name) / "counts"
        harness = """
#include "third_party/sqlite3/sqlite3.h"
#include <stdio.h>
static int emit(void *ctx,int n,char **vals,char **names) {
    puts(vals[0]); return 0;
}
int main(void) {
    sqlite3 *db;
    char line[4096];
    if(sqlite3_open(":memory:", &db))return 1;
    while(fgets(line,sizeof(line),stdin))
        if(sqlite3_exec(db,line,emit,0,0)!=SQLITE_OK){
            puts(sqlite3_errmsg(db));return 2;
        }
    return sqlite3_close(db);
}
"""
        subprocess.run(["gcc", "native/tasklens_sqlite.c", "-x", "c", "-", "-ldl",
                        "-lm", "-pthread", "-o", cls.sql], input=harness, text=True,
                       cwd=ROOT, check=True)

    def test_sql(self):
        rng = random.Random(17)
        queries = ["CREATE TABLE tasks(q TEXT, done INTEGER);"]
        expected = []
        for n in (0, 1, 5, 42, 1000):
            counts = [0]*4
            queries.append("DELETE FROM tasks;")
            for _ in range(n):
                i = rng.randrange(6)
                q = ("'I'", "'II'", "'III'", "'IV'", "NULL", "'IX'")[i]
                done = rng.randrange(2)
                queries.append(f"INSERT INTO tasks VALUES({q},{done});")
                if i < 4 and not done:
                    counts[i] += 1
            queries.append("SELECT tasklens_counts(q) FROM tasks WHERE done=0;")
            expected.append(counts)
        output = subprocess.check_output([self.sql], input=chr(10).join(queries), text=True)
        self.assertEqual([json.loads(line) for line in output.splitlines()], expected)

    def test_habits(self):
        import datetime
        start = datetime.date(2024, 2, 25)
        epoch = datetime.date(1970, 1, 1)
        for i in range(1500):
            day = start + datetime.timedelta(days=i)
            due = self.native.tl_due((day-epoch).days,(start-epoch).days,3,31)
            self.assertEqual(bool(due), i%3==0 and day.weekday()<5)
        self.assertEqual(self.native.tl_focus(3600,1500,300),3000)
        self.assertEqual(self.native.tl_badges(21,21),7)
        self.assertEqual(self.native.tl_streak(7,0),7)
        self.assertEqual(self.native.tl_streak(7,-1),0)
        sql = "SELECT habit_totals(a,g,t) FROM (SELECT 2 a,3 g,0 t UNION ALL SELECT 25,25,1);"
        result = subprocess.check_output([self.sql],input=sql,text=True)
        self.assertEqual(json.loads(result),[1,1500,27])

    def test_image(self):
        def pixels(a, b):
            return (ct.c_uint8*20)(*([a,a,a,255]*2 + [b,b,b,255]*2 + [7]*4))
        rgba = pixels(90, 150)
        self.assertEqual(self.prepare(rgba, 4, 1, 20), 85)
        self.assertLess(rgba[0], 90)
        self.assertGreater(rgba[8], 150)
        self.assertEqual(rgba[16:], [7]*4)
        rgba = pixels(0, 255)
        self.assertEqual(self.prepare(rgba, 4, 1, 20), 90)
        self.assertEqual(list(rgba), list(pixels(0, 255)))
        rgba[7] = 0
        self.assertEqual(self.prepare(rgba, 4, 1, 20), 0)
        self.assertEqual(self.prepare(rgba, 4, 1, 15), 0)
        self.assertEqual(self.prepare(None, 1, 1, 4), 0)


if __name__ == "__main__":
    unittest.main()
