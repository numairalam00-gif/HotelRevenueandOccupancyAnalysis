import glob
import os
import subprocess
import numpy as np
import pandas as pd
from pyspark.sql import SparkSession


def run_cmd(cmd, env=None, shell=False):
    """Run a shell/system command cleanly via subprocess."""
    print(f"Running: {cmd if isinstance(cmd, str) else ' '.join(cmd)}")
    subprocess.run(cmd, check=True, env=env, shell=shell)


def setup_environment():
    run_cmd("apt-get update -qq > /dev/null", shell=True)
    run_cmd(
        "apt-get install -y -qq openjdk-11-jdk-headless openjdk-17-jdk-headless > /dev/null",
        shell=True,
    )
    run_cmd(
        "wget -c -q --show-progress "
        "https://archive.apache.org/dist/hadoop/common/hadoop-3.3.6/hadoop-3.3.6.tar.gz",
        shell=True,
    )
    run_cmd(["tar", "-xzf", "hadoop-3.3.6.tar.gz"])
    run_cmd(["pip", "install", "-q", "pyspark"])

    os.environ["HADOOP_HOME"] = "/content/hadoop-3.3.6"
    os.environ["JAVA_HOME"] = "/usr/lib/jvm/java-17-openjdk-amd64"
    os.environ["PATH"] += ":/content/hadoop-3.3.6/bin"
    print("Setup done!")
    return "/usr/lib/jvm/java-11-openjdk-amd64"


def generate_dataset():
    rng = np.random.default_rng(7)
    N = 10000
    room_types = rng.choice(["Standard", "Deluxe", "Suite"], N)
    nights = rng.integers(1, 6, N)
    rates = {"Standard": 8000, "Deluxe": 14000, "Suite": 24000}

    bookings = pd.DataFrame({
        "id": range(1, N + 1),
        "room_type": room_types,
        "channel": rng.choice(["Booking.com", "Direct", "Agoda", "Walk-In"], N),
        "nights": nights,
        "total_bill": [rates[rt] * n for rt, n in zip(room_types, nights)],
        "status": rng.choice(["confirmed", "cancelled"], N, p=[0.75, 0.25]),
    })
    bookings.to_csv("hotel_bookings.csv", index=False)
    bookings.to_csv("hotel_bookings_hadoop.csv", index=False, header=False)
    print(bookings.head())


def run_hadoop_mapreduce(hadoop_java):
    with open("mapper.py", "w") as f:
        f.write("""#!/usr/bin/env python3
import sys
for line in sys.stdin:
    booking_id, room_type, channel, nights, total_bill, status = line.strip().split(",")
    if status == "confirmed":
        print(room_type + "\t1")
""")

    with open("reducer.py", "w") as f:
        f.write("""#!/usr/bin/env python3
import sys
current, total = None, 0
for line in sys.stdin:
    room_type, count = line.strip().split("\t")
    if room_type != current:
        if current:
            print(current + "\t" + str(total))
        current, total = room_type, 0
    total += int(count)
if current:
    print(current + "\t" + str(total))
""")

    hadoop_env = os.environ.copy()
    hadoop_env["JAVA_HOME"] = hadoop_java

    run_cmd(["chmod", "+x", "mapper.py", "reducer.py"])
    run_cmd(["rm", "-rf", "/content/hdfs", "/content/output"])
    run_cmd(["hadoop", "fs", "-mkdir", "-p", "/content/hdfs"], env=hadoop_env)
    run_cmd(["hadoop", "fs", "-put", "hotel_bookings_hadoop.csv", "/content/hdfs/"], env=hadoop_env)

    jar = glob.glob("/content/hadoop-3.3.6/share/hadoop/tools/lib/hadoop-streaming-*.jar")[0]
    run_cmd(
        f"hadoop jar {jar} -files mapper.py,reducer.py "
        f"-mapper mapper.py -reducer reducer.py "
        f"-input /content/hdfs/hotel_bookings_hadoop.csv "
        f"-output /content/output 2> hadoop_log.txt",
        env=hadoop_env,
        shell=True,
    )

    print("Confirmed bookings per room type (Hadoop MapReduce):")
    run_cmd("hadoop fs -cat /content/output/part-*", env=hadoop_env, shell=True)


def run_spark_sql():
    spark = SparkSession.builder.appName("HotelAnalysis").getOrCreate()
    spark.read.csv("hotel_bookings.csv", header=True, inferSchema=True).createOrReplaceTempView("bookings")

    print("Query 1: Total revenue per room type")
    spark.sql("""
        SELECT room_type, SUM(total_bill) AS revenue
        FROM bookings WHERE status = 'confirmed'
        GROUP BY room_type ORDER BY revenue DESC
    """).show()

    print("Query 2: Which booking channel gets the most confirmed bookings?")
    spark.sql("""
        SELECT channel, COUNT(*) AS confirmed_bookings
        FROM bookings WHERE status = 'confirmed'
        GROUP BY channel ORDER BY confirmed_bookings DESC
    """).show()


if __name__ == "__main__":
    hadoop_java = setup_environment()
    generate_dataset()
    run_hadoop_mapreduce(hadoop_java)
    run_spark_sql()
